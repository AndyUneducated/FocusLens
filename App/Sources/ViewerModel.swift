import AppKit
import CoreGraphics
import FocusLensKit
import Foundation
import Observation

/// How good the picture currently on screen is.
enum ImageQuality: Int, Comparable {
    case none, preview, display, full
    static func < (a: ImageQuality, b: ImageQuality) -> Bool { a.rawValue < b.rawValue }
}

/// Timings of the last photo switch, in milliseconds. Shown in the debug overlay and checked by
/// the end-to-end tests, because browsing speed is a product requirement.
struct LoadTimings: Equatable {
    var firstPaint: Double?
    var display: Double?
    var metadata: Double?
    var analysis: Double?
    var servedFromCache = false
}

/// A thread-safe "which photo is current" token, so background work can drop out when the user
/// has already moved on.
final class GenerationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func advance() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
    func isCurrent(_ v: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return v == value }
}

/// State and behaviour of the viewer window.
@MainActor
@Observable
final class ViewerModel {
    let settings: Settings

    // Folder
    private(set) var photos: [PhotoItem] = []
    private(set) var index = 0
    private(set) var folder: URL?
    var current: PhotoItem? { photos.indices.contains(index) ? photos[index] : nil }

    // Current photo
    private(set) var image: CGImage?
    private(set) var imageQuality: ImageQuality = .none
    /// The current file could not be decoded at all.
    private(set) var decodeFailed = false
    /// True pixel size of the photo, used for the 100 % zoom level.
    private(set) var imagePixelSize: CGSize = .zero
    private(set) var metadata: PhotoMetadata?
    private(set) var histogram: Histogram?
    private(set) var clipping: ClippingResult?
    private(set) var sharpness: SharpnessMap?
    private(set) var sharpnessOverlay: CGImage?
    private(set) var isAnalysingSharpness = false
    private(set) var isAnalysingSensor = false
    private(set) var timings = LoadTimings()

    // Overlays
    var showFocus = true
    var showSharpness = false { didSet { if showSharpness { ensureSharpness() } } }
    var showHighlights = false
    var showShadows = false

    // Zoom: the canvas owns the gesture state; the model only carries the fit / 100 % intent.
    var isActualSize = false { didSet { if isActualSize { ensureFullResolution() } } }

    var toast: String?
    private var toastTask: Task<Void, Never>?

    // Infrastructure
    private let registry: MetadataRegistry
    private let imageCache: ImageCache
    private var metadataCache: [URL: PhotoMetadata] = [:]
    /// Bumped whenever the cache is emptied, so a read that started before cannot refill it with
    /// facts about the old grouping of files.
    private var metadataEpoch = 0
    private let token = GenerationToken()
    private var generation = 0
    private let interactiveQueue: OperationQueue
    private let prefetchQueue: OperationQueue
    private let sensorQueue: OperationQueue
    private var sensorCache: [URL: SensorClipMap] = [:]
    private let displayMaxPixel: Int
    /// Turns a RAW file into a per-pixel sensor verdict. Replaceable, so tests can stub it.
    var sensorAnalyzer: (@Sendable (URL) -> SensorClipMap?)? = { SensorAnalyzer.clipMap(rawURL: $0) }

    init(settings: Settings, registry: MetadataRegistry = .standard) {
        self.settings = settings
        self.registry = registry
        let ramMB = Int(ProcessInfo.processInfo.physicalMemory / 1_048_576)
        imageCache = ImageCache(megabytes: min(max(ramMB / 5, 512), 4096))
        interactiveQueue = OperationQueue()
        interactiveQueue.maxConcurrentOperationCount = 4
        interactiveQueue.qualityOfService = .userInitiated
        prefetchQueue = OperationQueue()
        prefetchQueue.maxConcurrentOperationCount = 2
        prefetchQueue.qualityOfService = .utility
        sensorQueue = OperationQueue()
        sensorQueue.maxConcurrentOperationCount = 1
        sensorQueue.qualityOfService = .utility
        let screenPixels = NSScreen.screens.map { max($0.frame.width, $0.frame.height) * $0.backingScaleFactor }.max() ?? 3456
        displayMaxPixel = min(max(Int(screenPixels), 2048), 6016)
    }

    // MARK: Opening

    /// Opens a photo (showing its folder) or a folder (showing its first photo).
    func open(_ url: URL) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
        let files: [URL]
        if isDirectory.boolValue {
            folder = url
            files = PhotoLibrary.imageFiles(in: url)
        } else {
            folder = url.deletingLastPathComponent()
            files = PhotoLibrary.imageFiles(in: url.deletingLastPathComponent())
        }
        photos = PhotoLibrary.photos(from: files, mergePairs: settings.mergePairs)
        if photos.isEmpty, !isDirectory.boolValue, PhotoLibrary.isSupported(url) {
            photos = [PhotoItem(displayURL: url)]
        }
        resetMetadataCache() // the folder may have gained or lost files since it was last listed
        let start = isDirectory.boolValue ? 0 : (PhotoLibrary.index(of: url, in: photos) ?? 0)
        guard !photos.isEmpty else { clearCurrent(); return }
        show(start)
    }

    /// Re-groups the folder after the "merge pairs" setting changed, staying on the same shot.
    func regroup() {
        guard let folder, let anchor = current?.displayURL else { return }
        photos = PhotoLibrary.photos(from: PhotoLibrary.imageFiles(in: folder), mergePairs: settings.mergePairs)
        guard !photos.isEmpty else { clearCurrent(); return }
        let base = anchor.deletingPathExtension().lastPathComponent
        let target = PhotoLibrary.index(of: anchor, in: photos)
            ?? photos.firstIndex { $0.baseName == base } ?? min(index, photos.count - 1)
        resetMetadataCache()
        show(target)
    }

    func next() { if index + 1 < photos.count { show(index + 1) } }
    func previous() { if index > 0 { show(index - 1) } }
    func first() { if !photos.isEmpty, index != 0 { show(0) } }
    func last() { if !photos.isEmpty, index != photos.count - 1 { show(photos.count - 1) } }
    func select(_ i: Int) { if photos.indices.contains(i), i != index { show(i) } }

    private func resetMetadataCache() {
        metadataCache.removeAll()
        metadataEpoch += 1
    }

    private func clearCurrent() {
        generation = token.advance()
        image = nil
        imageQuality = .none
        metadata = nil
        histogram = nil
        clipping = nil
        sharpness = nil
        sharpnessOverlay = nil
    }

    // MARK: Showing a photo

    private func show(_ i: Int) {
        let gen = token.advance()
        generation = gen
        index = i
        let photo = photos[i]
        let url = photo.displayURL
        let started = Date()
        var t = LoadTimings()

        decodeFailed = false
        histogram = nil
        clipping = nil
        sharpness = nil
        sharpnessOverlay = nil
        isAnalysingSharpness = false
        isAnalysingSensor = false
        isActualSize = false
        imagePixelSize = .zero

        // Whatever is already in memory goes on screen within this run-loop turn.
        if let cached = imageCache.image(for: Self.key(url, .display)) {
            image = cached
            imageQuality = .display
            t.firstPaint = 0
            t.display = 0
            t.servedFromCache = true
        } else if let preview = imageCache.image(for: Self.key(url, .preview)) {
            image = preview
            imageQuality = .preview
            t.firstPaint = 0
        } else {
            imageQuality = .none // keep the previous picture up until the new one arrives
        }
        if let cached = metadataCache[url] {
            metadata = cached
            t.metadata = 0
            applySize(from: cached)
        } else {
            metadata = nil
        }
        timings = t

        let registry = registry, cache = imageCache, token = token, maxPixel = displayMaxPixel
        let epoch = metadataEpoch
        let needsPreview = imageQuality == .none
        let needsDisplay = imageQuality < .display
        let needsMetadata = metadata == nil

        if needsMetadata {
            interactiveQueue.addOperation {
                guard token.isCurrent(gen) else { return }
                let m = registry.read(photo)
                let ms = Date().timeIntervalSince(started) * 1000
                Task { @MainActor in
                    if self.metadataEpoch == epoch { self.metadataCache[url] = m }
                    guard self.generation == gen else { return }
                    self.metadata = m
                    self.timings.metadata = ms
                    self.applySize(from: m)
                }
            }
        }
        if needsPreview {
            interactiveQueue.addOperation {
                guard token.isCurrent(gen), let preview = ImageLoader.embeddedPreview(of: url) else { return }
                cache.store(preview, for: Self.key(url, .preview))
                let ms = Date().timeIntervalSince(started) * 1000
                Task { @MainActor in
                    guard self.generation == gen, self.imageQuality < .preview else { return }
                    self.image = preview
                    self.imageQuality = .preview
                    self.timings.firstPaint = ms
                }
            }
        }
        interactiveQueue.addOperation {
            guard token.isCurrent(gen) else { return }
            var display = cache.image(for: Self.key(url, .display))
            if needsDisplay || display == nil {
                display = ImageLoader.image(of: url, maxPixel: maxPixel)
                if let display { cache.store(display, for: Self.key(url, .display)) }
            }
            guard let display else {
                // Never leave the previous photo on screen under this photo's name.
                Task { @MainActor in
                    guard self.generation == gen, self.imageQuality < .display else { return }
                    if self.imageQuality == .none { self.image = nil }
                    self.decodeFailed = true
                }
                return
            }
            let ms = Date().timeIntervalSince(started) * 1000
            Task { @MainActor in
                guard self.generation == gen else { return }
                if self.imageQuality < .display {
                    self.image = display
                    self.imageQuality = .display
                    self.timings.display = ms
                    if self.timings.firstPaint == nil { self.timings.firstPaint = ms }
                }
                if self.isActualSize { self.ensureFullResolution() }
                if self.showSharpness { self.ensureSharpness() }
            }
            // Tonal analysis runs on a small copy, so it is ready moments after the picture.
            guard token.isCurrent(gen), let buffer = RGBA8Buffer(image: display, maxPixel: 1400) else { return }
            let histogram = Histogram(buffer: buffer)
            let clipping = ClippingAnalyzer.analyze(buffer)
            let analysisMs = Date().timeIntervalSince(started) * 1000
            Task { @MainActor in
                guard self.generation == gen else { return }
                self.histogram = histogram
                self.clipping = clipping
                self.timings.analysis = analysisMs
                self.startSensorAnalysis(photo: photo, buffer: buffer, generation: gen)
            }
        }
        prefetch(around: i, generation: gen)
    }

    private func applySize(from m: PhotoMetadata) {
        if let w = m.image.pixelWidth, let h = m.image.pixelHeight {
            imagePixelSize = CGSize(width: w, height: h)
        }
    }

    /// Decodes the neighbours so the next arrow press is instant.
    private func prefetch(around i: Int, generation gen: Int) {
        prefetchQueue.cancelAllOperations()
        let registry = registry, cache = imageCache, token = token, maxPixel = displayMaxPixel
        let epoch = metadataEpoch
        for offset in [1, -1, 2, -2] {
            let j = i + offset
            guard photos.indices.contains(j) else { continue }
            let photo = photos[j]
            let url = photo.displayURL
            let hasMetadata = metadataCache[url] != nil
            let op = BlockOperation()
            op.addExecutionBlock { [unowned op] in
                guard !op.isCancelled, token.isCurrent(gen) else { return }
                if !hasMetadata {
                    let m = registry.read(photo)
                    Task { @MainActor in if self.metadataEpoch == epoch { self.metadataCache[url] = m } }
                }
                guard !op.isCancelled, token.isCurrent(gen), cache.image(for: Self.key(url, .display)) == nil else { return }
                if let display = ImageLoader.image(of: url, maxPixel: maxPixel) {
                    cache.store(display, for: Self.key(url, .display))
                }
            }
            prefetchQueue.addOperation(op)
        }
    }

    nonisolated static func key(_ url: URL, _ quality: ImageQuality) -> String { "\(url.path)#\(quality.rawValue)" }

    // MARK: On-demand work

    /// Loads every pixel of the photo, needed to judge sharpness at 100 %.
    private func ensureFullResolution() {
        guard let photo = current, imageQuality == .display || imageQuality == .preview else { return }
        let url = photo.displayURL
        if let displayed = image, imagePixelSize != .zero,
           CGFloat(max(displayed.width, displayed.height)) >= max(imagePixelSize.width, imagePixelSize.height) {
            imageQuality = .full
            return
        }
        let gen = generation, cache = imageCache, token = token
        interactiveQueue.addOperation {
            guard token.isCurrent(gen) else { return }
            let full = cache.image(for: Self.key(url, .full)) ?? ImageLoader.image(of: url, maxPixel: nil)
            guard let full else { return }
            cache.store(full, for: Self.key(url, .full))
            Task { @MainActor in
                guard self.generation == gen, self.imageQuality < .full else { return }
                self.image = full
                self.imageQuality = .full
            }
        }
    }

    /// Computes the sharpness map from full-resolution pixels (not from the screen-size copy,
    /// which would hide exactly the fine detail that tells sharp from soft).
    private func ensureSharpness() {
        guard let photo = current, sharpness == nil, !isAnalysingSharpness else { return }
        let url = photo.displayURL, gen = generation, cache = imageCache, token = token
        isAnalysingSharpness = true
        interactiveQueue.addOperation {
            guard token.isCurrent(gen) else { return }
            let full = cache.image(for: Self.key(url, .full)) ?? ImageLoader.image(of: url, maxPixel: nil)
            guard let full, let gray = Gray8Buffer(image: full) else {
                Task { @MainActor in if self.generation == gen { self.isAnalysingSharpness = false } }
                return
            }
            cache.store(full, for: Self.key(url, .full))
            let map = SharpnessAnalyzer.analyze(gray)
            let overlay = map.overlayImage()
            Task { @MainActor in
                guard self.generation == gen else { return }
                self.sharpness = map
                self.sharpnessOverlay = overlay
                self.isAnalysingSharpness = false
            }
        }
    }

    private func startSensorAnalysis(photo: PhotoItem, buffer: RGBA8Buffer, generation gen: Int) {
        guard let rawURL = photo.rawURL, let analyzer = sensorAnalyzer else { return }
        let token = token
        if let cached = sensorCache[rawURL] {
            clipping = ClippingAnalyzer.analyze(buffer, sensor: cached)
            return
        }
        isAnalysingSensor = true
        // Unpacking a RAW takes around half a second, so it runs behind the picture and the
        // neighbour prefetch, and never on the queue that puts photos on screen.
        sensorQueue.addOperation {
            guard token.isCurrent(gen) else {
                Task { @MainActor in if self.generation == gen { self.isAnalysingSensor = false } }
                return
            }
            let sensor = analyzer(rawURL)
            let result = sensor.map { ClippingAnalyzer.analyze(buffer, sensor: $0) }
            Task { @MainActor in
                if let sensor {
                    if self.sensorCache.count >= 6 { self.sensorCache.removeAll() }
                    self.sensorCache[rawURL] = sensor
                }
                guard self.generation == gen else { return }
                if let result { self.clipping = result }
                self.isAnalysingSensor = false
            }
        }
    }

    /// Relative detail inside the focus frame (0...1), once the sharpness map exists.
    var detailAtFocus: Float? {
        guard let frame = metadata?.focus?.frame, let sharpness else { return nil }
        return sharpness.mean(in: frame)
    }

    /// `true` once nothing is loading for the current photo. Used by the end-to-end runner.
    var isSettled: Bool {
        guard current != nil else { return true }
        if decodeFailed { return metadata != nil }
        let imageReady = isActualSize ? imageQuality == .full : imageQuality >= .display
        let sharpnessReady = !showSharpness || sharpness != nil
        return imageReady && metadata != nil && histogram != nil && sharpnessReady && !isAnalysingSensor
    }

    // MARK: Copy

    /// Copies the current photo (both files of a pair) to the destination chosen in Settings.
    func copyCurrent() {
        let lang = settings.language
        guard let photo = current else { showToast(lang.text(.nothingToCopy)); return }
        do {
            let copied = try CopyService.copy(photo, to: settings.copyDestination)
            let names = copied.map(\.lastPathComponent).joined(separator: ", ")
            showToast(lang.text(.copiedTo, names, settings.copyDestination.lastPathComponent))
        } catch CopyService.CopyError.destinationIsSourceFolder {
            showToast(lang.text(.copySameFolder))
        } catch {
            showToast(lang.text(.copyFailed, error.localizedDescription))
        }
    }

    func chooseCopyDestination() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.copyDestination
        if panel.runModal() == .OK, let url = panel.url { settings.copyDestinationPath = url.path }
    }

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    // MARK: Titles

    var windowTitle: String { current?.baseName ?? "FocusLens" }

    var formatBadge: String? {
        guard let photo = current else { return nil }
        return photo.allURLs.map { $0.pathExtension.uppercased() }.joined(separator: " + ")
    }

    var positionText: String { photos.isEmpty ? "" : "\(index + 1) / \(photos.count)" }
}
