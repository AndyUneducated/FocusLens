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
    /// The first picture came from a prefetched preview (no wait, but not yet full quality).
    var previewFromCache = false
}

/// What happened to one photo while it was the current one. Collected so rapid browsing can be
/// measured: did every photo get a picture, and how long did it take.
struct NavigationSample {
    var index: Int
    var firstPaint: Double?
    var display: Double?
    var servedFromCache: Bool
    var previewFromCache: Bool
    /// How long the photo stayed current, in milliseconds.
    var dwell: Double
}

/// A thread-safe "which photo is current" token, so background work can drop out when the user
/// has already moved on.
final class GenerationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func advance() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
    func isCurrent(_ v: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return v == value }
}

/// Where the user is in the folder, readable from background queues, so look-ahead work that
/// has fallen out of the window can drop out instead of decoding something nobody will see.
final class BrowsingFocus: @unchecked Sendable {
    private let lock = NSLock()
    private var index = 0
    private var direction = 1
    private var paused = false
    private var simulatedAvailable: UInt64?
    private var memorySkips = 0

    func move(to newIndex: Int, direction newDirection: Int) { lock.lock(); index = newIndex; direction = newDirection; lock.unlock() }
    func position() -> (index: Int, direction: Int) { lock.lock(); defer { lock.unlock() }; return (index, direction) }
    func setPaused(_ value: Bool) { lock.lock(); paused = value; lock.unlock() }
    var isPaused: Bool { lock.lock(); defer { lock.unlock() }; return paused }
    /// Tests can pretend the machine is short of memory.
    func simulateAvailable(_ bytes: UInt64?) { lock.lock(); simulatedAvailable = bytes; lock.unlock() }
    func availableBytes() -> UInt64 { lock.lock(); let s = simulatedAvailable; lock.unlock(); return s ?? SystemMemory.availableBytes() }
    func noteMemorySkip() { lock.lock(); memorySkips += 1; lock.unlock() }
    var memorySkipCount: Int { lock.lock(); defer { lock.unlock() }; return memorySkips }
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
    private(set) var softOverlay: CGImage?
    private(set) var isAnalysingSharpness = false
    private(set) var isAnalysingSensor = false
    private(set) var timings = LoadTimings()
    /// One entry per photo left behind, newest last (bounded).
    private(set) var navigationLog: [NavigationSample] = []
    private var shownAt = Date()
    /// Wall-clock time the very first picture appeared, for launch measurements.
    private(set) var firstPictureDate: Date?
    /// How long listing and grouping the folder took on the last open, in milliseconds.
    private(set) var lastListingMs: Double = 0

    // Overlays
    var showFocus = true
    var showSharpness = false { didSet { if showSharpness { ensureSharpness() } } }
    /// HDR display on or off. Changing it decodes the photo again, since the pixels differ.
    var showHDR: Bool {
        get { settings.showHDR }
        set {
            guard newValue != settings.showHDR else { return }
            settings.showHDR = newValue
            prefetchQueue.cancelAllOperations()
            imageCache.removeAll()
            // Same photo, decoded differently: the canvas keeps its zoom, since the photo is the same.
            if !photos.isEmpty { show(index, sameView: true) }
        }
    }
    /// True when the picture on screen holds highlights above SDR white.
    var isShowingHDR: Bool { image.map(ImageLoader.isHDR) ?? false }

    /// Marks what is out of focus or blurred; drawn from the same map as the sharp areas.
    var showSoft = false { didSet { if showSoft { ensureSharpness() } } }
    var showHighlights = false
    var showShadows = false

    // Zoom: the canvas alone holds it. The model keeps what the canvas last reported, for the
    // toolbar to show, and hands the canvas numbered commands. It never pushes a zoom *state*
    // back: a second copy of the truth is what once reset the zoom in the middle of a gesture.
    private(set) var zoom = ZoomState()
    private(set) var zoomCommand: ZoomCommand?
    /// The zoom control in the toolbar is open.
    var zoomPopoverOpen = false
    static let maxZoomPercent = 800.0

    /// Called by the canvas after the zoom on screen changed.
    func zoomReported(_ state: ZoomState) {
        if zoom != state { zoom = state }
    }

    private func send(_ target: ZoomCommand.Target) {
        zoomCommand = ZoomCommand(id: (zoomCommand?.id ?? 0) + 1, target: target)
    }

    func zoomToFit() {
        send(.fit)
        zoom.percent = zoom.fitPercent
        zoom.isFit = true
        zoom.isActual = abs(zoom.fitPercent - 100) < 0.01
    }

    /// Zooms to a percentage of real pixels, between "fits the window" and 800 %.
    func zoom(toPercent percent: Double) {
        let wanted = min(max(percent, zoom.fitPercent), Self.maxZoomPercent)
        guard wanted > zoom.fitPercent * 1.001 else { return zoomToFit() }
        send(.percent(wanted))
        // Shown at once, so a slider being dragged does not wait for the canvas to answer.
        zoom.percent = wanted
        zoom.isFit = false
        zoom.isActual = abs(wanted - 100) < 0.01
        if wanted >= 100 { requestFullResolution() }
    }

    /// One step in (+1) or out (-1), stopping at 100 % on the way past.
    func zoomStep(_ direction: Int) {
        let current = zoom.percent
        var next = direction > 0 ? current * 1.5 : current / 1.5
        if abs(current - 100) > 0.5, (current < 100) != (next < 100) { next = 100 }
        zoom(toPercent: next)
    }

    /// 100 %: one photo pixel on one screen pixel.
    var isActualSize: Bool {
        get { zoom.isActual }
        set {
            guard newValue != zoom.isActual else { return }
            if newValue {
                send(.actual)
                requestFullResolution()
            } else {
                zoomToFit()
            }
        }
    }

    var toast: String?
    private var toastTask: Task<Void, Never>?

    // Infrastructure
    private let registry: MetadataRegistry
    private let imageCache: ImageCache
    /// Small look-ahead pictures, kept apart so large images cannot push them out.
    private let previewCache: ImageCache
    let memoryPolicy: MemoryPolicy
    let focus = BrowsingFocus()
    private let previewQueue: OperationQueue
    private var queuedPreviews: Set<URL> = []
    private var direction = 1
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private(set) var memoryPressureEvents = 0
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
        let policy = MemoryPolicy(physicalBytes: Self.physicalMemoryForPolicy())
        memoryPolicy = policy
        imageCache = ImageCache(megabytes: policy.displayCacheMB)
        previewCache = ImageCache(megabytes: policy.previewCacheMB)
        // One preview at a time, at low priority: look-ahead must never compete with the photo
        // the user is actually waiting for.
        previewQueue = OperationQueue()
        previewQueue.maxConcurrentOperationCount = 1
        previewQueue.qualityOfService = .utility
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
        watchMemoryPressure()
        settings.onGroupingChange = { [weak self] in self?.regroup() }
    }

    /// `FOCUSLENS_SIMULATE_RAM_GB` lets tests run the policy of a smaller machine.
    private static func physicalMemoryForPolicy() -> UInt64 {
        if let text = ProcessInfo.processInfo.environment["FOCUSLENS_SIMULATE_RAM_GB"], let gb = Double(text), gb > 0 {
            return UInt64(gb * 1_073_741_824)
        }
        return SystemMemory.physicalBytes
    }

    /// When macOS reports memory pressure, give back everything speculative at once and stop
    /// looking ahead until the pressure is gone.
    private func watchMemoryPressure() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical, .normal], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let event = source.data
                if event.contains(.warning) || event.contains(.critical) {
                    self.handleMemoryPressure()
                } else if event.contains(.normal) {
                    self.focus.setPaused(false)
                }
            }
        }
        source.resume()
        memoryPressureSource = source
    }

    func handleMemoryPressure() {
        memoryPressureEvents += 1
        focus.setPaused(true)
        prefetchQueue.cancelAllOperations()
        previewQueue.cancelAllOperations()
        queuedPreviews.removeAll()
        // The picture on screen is held by `image`; everything else can be decoded again.
        imageCache.removeAll()
        previewCache.removeAll()
        sensorCache.removeAll()
    }

    // MARK: Opening

    /// Opens a photo (showing its folder) or a folder (showing its first photo).
    func open(_ url: URL) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
        let listingStarted = Date()
        let files: [URL]
        if isDirectory.boolValue {
            folder = url
            files = PhotoLibrary.imageFiles(in: url)
        } else {
            folder = url.deletingLastPathComponent()
            files = PhotoLibrary.imageFiles(in: url.deletingLastPathComponent())
        }
        photos = PhotoLibrary.photos(from: files, mergePairs: settings.mergePairs, showRAW: settings.pairDisplay == .raw)
        lastListingMs = Date().timeIntervalSince(listingStarted) * 1000
        if photos.isEmpty, !isDirectory.boolValue, PhotoLibrary.isSupported(url) {
            photos = [PhotoItem(displayURL: url)]
        }
        // Opening a photo gets the machine's full attention: look-ahead waits until it is on screen.
        previewQueue.cancelAllOperations()
        queuedPreviews.removeAll()
        previewQueue.isSuspended = true
        direction = 1
        resetMetadataCache() // the folder may have gained or lost files since it was last listed
        let start = isDirectory.boolValue ? 0 : (PhotoLibrary.index(of: url, in: photos) ?? 0)
        guard !photos.isEmpty else { clearCurrent(); return }
        show(start)
    }

    /// Re-groups the folder after the "merge pairs" setting changed, staying on the same shot.
    func regroup() {
        guard let folder, let anchor = current?.displayURL else { return }
        photos = PhotoLibrary.photos(from: PhotoLibrary.imageFiles(in: folder), mergePairs: settings.mergePairs, showRAW: settings.pairDisplay == .raw)
        guard !photos.isEmpty else { clearCurrent(); return }
        let base = anchor.deletingPathExtension().lastPathComponent
        let target = PhotoLibrary.index(of: anchor, in: photos)
            ?? photos.firstIndex { $0.baseName == base } ?? min(index, photos.count - 1)
        resetMetadataCache()
        show(target)
    }

    func clearNavigationLog() { navigationLog.removeAll() }

    func next() { if index + 1 < photos.count { previewQueue.isSuspended = false; show(index + 1) } }
    func previous() { if index > 0 { previewQueue.isSuspended = false; show(index - 1) } }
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
        imagePixelSize = .zero
        decodeFailed = false
        isAnalysingSharpness = false
        isAnalysingSensor = false
        metadata = nil
        histogram = nil
        clipping = nil
        sharpness = nil
        sharpnessOverlay = nil
        softOverlay = nil
    }

    // MARK: Showing a photo

    private func show(_ i: Int, sameView: Bool = false) {
        if !sameView, current != nil, imageQuality != .none || timings.firstPaint != nil || image != nil || !navigationLog.isEmpty || generation > 0 {
            if navigationLog.count >= 4000 { navigationLog.removeFirst(2000) }
            navigationLog.append(NavigationSample(index: index, firstPaint: timings.firstPaint, display: timings.display,
                                                  servedFromCache: timings.servedFromCache, previewFromCache: timings.previewFromCache,
                                                  dwell: Date().timeIntervalSince(shownAt) * 1000))
        }
        shownAt = Date()
        if i != index { direction = i > index ? 1 : -1 }
        focus.move(to: i, direction: direction)
        let gen = token.advance()
        generation = gen
        // The canvas will stay zoomed in on this photo and ask for every pixel of it; until it
        // has, the photo is not finished loading (the end-to-end runner waits on this).
        if !zoom.isFit, zoom.percent >= 99.9, sameView || settings.photoChangeZoom != .fit { expectFullGeneration = gen }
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
        softOverlay = nil
        isAnalysingSharpness = false
        isAnalysingSensor = false
        imagePixelSize = .zero

        // Whatever is already in memory goes on screen within this run-loop turn.
        if let cached = imageCache.image(for: Self.key(url, .display, hdr: settings.showHDR)) {
            image = cached
            imageQuality = .display
            t.firstPaint = 0
            t.display = 0
            t.servedFromCache = true
        } else if let preview = previewCache.image(for: url.path) {
            image = preview
            imageQuality = .preview
            t.firstPaint = 0
            t.previewFromCache = true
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
        if image != nil, t.firstPaint != nil, firstPictureDate == nil { firstPictureDate = Date() }

        let registry = registry, cache = imageCache, previews = previewCache, token = token, maxPixel = displayMaxPixel
        let hdr = settings.showHDR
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
                previews.store(preview, for: url.path)
                let ms = Date().timeIntervalSince(started) * 1000
                Task { @MainActor in
                    guard self.generation == gen, self.imageQuality < .preview else { return }
                    self.image = preview
                    self.imageQuality = .preview
                    self.timings.firstPaint = ms
                    if self.firstPictureDate == nil { self.firstPictureDate = Date() }
                }
            }
        }
        interactiveQueue.addOperation {
            guard token.isCurrent(gen) else { return }
            var display = cache.image(for: Self.key(url, .display, hdr: hdr))
            if needsDisplay || display == nil {
                if PhotoLibrary.isRAW(url) {
                    // A RAW is developed in full either way (a reduced decode is a soft draft),
                    // so keep the full picture: zooming in then needs no second development.
                    if let full = cache.image(for: Self.key(url, .full, hdr: hdr)) ?? ImageLoader.image(of: url, maxPixel: nil, hdr: hdr) {
                        cache.store(full, for: Self.key(url, .full, hdr: hdr))
                        display = ImageLoader.resampled(full, maxPixel: maxPixel)
                    }
                } else {
                    display = ImageLoader.image(of: url, maxPixel: maxPixel, hdr: hdr)
                }
                if let display { cache.store(display, for: Self.key(url, .display, hdr: hdr)) }
            }
            guard let display else {
                // Never leave the previous photo on screen under this photo's name.
                Task { @MainActor in
                    guard self.generation == gen, self.imageQuality < .display else { return }
                    if self.imageQuality == .none { self.image = nil }
                    self.decodeFailed = true
                    self.previewQueue.isSuspended = false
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
                    if self.firstPictureDate == nil { self.firstPictureDate = Date() }
                }
                // Only now, with the current photo done, start decoding its neighbours in full.
                self.prefetch(around: i, generation: gen)
                self.previewQueue.isSuspended = false
                if self.fullRequestedGeneration == self.generation { self.ensureFullResolution() }
                if self.showSharpness || self.showSoft { self.ensureSharpness() }
            }
            // Tonal analysis runs on a small copy, so it is ready moments after the picture.
            // An HDR picture is analysed from its standard-range rendering, so the histogram and
            // the clipping figures do not depend on whether HDR is being displayed.
            // It is decoded exactly as the picture would be with HDR off, so the figures match.
            let tonal = ImageLoader.isHDR(display) ? (ImageLoader.image(of: url, maxPixel: maxPixel) ?? display) : display
            guard token.isCurrent(gen), let buffer = RGBA8Buffer(image: tonal, maxPixel: 1400) else { return }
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
        // Neighbours in full quality wait until this photo is on screen in full quality, so a held
        // arrow key does not start decodes that are abandoned a moment later.
        if imageQuality >= .display { prefetch(around: i, generation: gen) }
        schedulePreviews(around: i)
    }

    /// Queues small previews for the photos ahead (and a few behind). Unlike the full-quality
    /// prefetch this is not restarted on every key press: each job checks, when its turn comes,
    /// whether its photo is still near the current one and whether memory allows it.
    private func schedulePreviews(around i: Int) {
        guard !focus.isPaused else { return }
        let policy = memoryPolicy, focus = focus, previews = previewCache, display = imageCache
        // When this photo is already on screen in full, its nearest neighbours are about to be
        // decoded in full as well; a preview for them would be the same work done twice.
        let fullPrefetchCovers = imageQuality >= .display
        let hdr = settings.showHDR
        for j in policy.previewOrder(around: i, direction: direction, count: photos.count) {
            if fullPrefetchCovers, abs(j - i) <= 2 { continue }
            let url = photos[j].displayURL
            guard !queuedPreviews.contains(url), previews.image(for: url.path) == nil,
                  display.image(for: Self.key(url, .display, hdr: hdr)) == nil else { continue }
            queuedPreviews.insert(url)
            previewQueue.addOperation {
                defer { Task { @MainActor in self.queuedPreviews.remove(url) } }
                let now = focus.position()
                guard !focus.isPaused, policy.isInPreviewWindow(j, around: now.index, direction: now.direction) else { return }
                guard policy.allowsPrefetch(availableBytes: focus.availableBytes(), footprintBytes: SystemMemory.processFootprintBytes()) else {
                    focus.noteMemorySkip()
                    return
                }
                guard previews.image(for: url.path) == nil, display.image(for: Self.key(url, .display, hdr: hdr)) == nil,
                      let preview = ImageLoader.lookAheadPreview(of: url) else { return }
                previews.store(preview, for: url.path)
            }
        }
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
        let hdr = settings.showHDR
        let epoch = metadataEpoch, policy = memoryPolicy, focus = focus
        for offset in (direction >= 0 ? [1, -1, 2, -2] : [-1, 1, -2, 2]) {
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
                guard !op.isCancelled, token.isCurrent(gen), cache.image(for: Self.key(url, .display, hdr: hdr)) == nil else { return }
                guard !focus.isPaused, policy.allowsPrefetch(availableBytes: focus.availableBytes(), footprintBytes: SystemMemory.processFootprintBytes()) else {
                    focus.noteMemorySkip()
                    return
                }
                // Developing a RAW holds the whole frame in memory for a moment; two at once
                // would double that for work the user may never look at.
                let isRAW = PhotoLibrary.isRAW(url)
                if isRAW { Self.rawPrefetchLock.lock() }
                defer { if isRAW { Self.rawPrefetchLock.unlock() } }
                guard !op.isCancelled, token.isCurrent(gen), cache.image(for: Self.key(url, .display, hdr: hdr)) == nil,
                      policy.allowsPrefetch(availableBytes: focus.availableBytes(), footprintBytes: SystemMemory.processFootprintBytes()) else { return }
                if let display = ImageLoader.image(of: url, maxPixel: maxPixel, hdr: hdr) {
                    cache.store(display, for: Self.key(url, .display, hdr: hdr))
                }
            }
            prefetchQueue.addOperation(op)
        }
    }

    nonisolated private static let rawPrefetchLock = NSLock()

    /// HDR and standard-range decodes of a file are different pictures, so they are cached apart.
    /// A decode that finishes after the HDR switch changed then lands under its own key and can
    /// never be shown in the wrong mode.
    nonisolated static func key(_ url: URL, _ quality: ImageQuality, hdr: Bool) -> String {
        "\(url.path)#\(quality.rawValue)\(hdr ? "#hdr" : "")"
    }

    // MARK: On-demand work

    private var fullRequestedGeneration = -1
    private var expectFullGeneration = -1

    /// The canvas is showing the photo larger than the picture it was given has pixels for.
    func requestFullResolution() {
        guard imageQuality == .display || imageQuality == .preview, fullRequestedGeneration != generation else { return }
        fullRequestedGeneration = generation
        ensureFullResolution()
    }

    /// Loads every pixel of the photo, needed to judge sharpness at 100 % and at any zoom past
    /// what the screen-size picture can show.
    private func ensureFullResolution() {
        guard let photo = current, imageQuality == .display || imageQuality == .preview else { return }
        let url = photo.displayURL
        // Only a real decode may stand in for the full picture, never the camera's preview.
        if imageQuality == .display, let displayed = image, imagePixelSize != .zero,
           CGFloat(max(displayed.width, displayed.height)) >= max(imagePixelSize.width, imagePixelSize.height) {
            imageQuality = .full
            return
        }
        let gen = generation, cache = imageCache, token = token, hdr = settings.showHDR
        interactiveQueue.addOperation {
            guard token.isCurrent(gen) else { return }
            let full = cache.image(for: Self.key(url, .full, hdr: hdr)) ?? ImageLoader.image(of: url, maxPixel: nil, hdr: hdr)
            guard let full else { return }
            cache.store(full, for: Self.key(url, .full, hdr: hdr))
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
            // Sharpness is measured on the standard-range pixels: an HDR picture drawn into a
            // grey bitmap would lose its bright detail to clipping.
            let full = cache.image(for: Self.key(url, .full, hdr: false)) ?? ImageLoader.image(of: url, maxPixel: nil)
            guard let full, let gray = Gray8Buffer(image: full) else {
                Task { @MainActor in if self.generation == gen { self.isAnalysingSharpness = false } }
                return
            }
            cache.store(full, for: Self.key(url, .full, hdr: false))
            let map = SharpnessAnalyzer.analyze(gray)
            let overlay = map.overlayImage(), soft = map.softOverlayImage()
            Task { @MainActor in
                guard self.generation == gen else { return }
                self.sharpness = map
                self.sharpnessOverlay = overlay
                self.softOverlay = soft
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
        let stillSmall = image.map { CGFloat($0.width) < imagePixelSize.width - 1 } ?? true
        let wantsFull = fullRequestedGeneration == generation || (expectFullGeneration == generation && stillSmall)
        let imageReady = wantsFull ? imageQuality == .full : imageQuality >= .display
        let sharpnessReady = !(showSharpness || showSoft) || sharpness != nil
        return imageReady && metadata != nil && histogram != nil && sharpnessReady && !isAnalysingSensor
    }

    // MARK: Copy

    /// Copies the current photo (both files of a pair) to the destination chosen in Settings.
    func copyCurrent() {
        let lang = settings.language
        guard let photo = current else { showToast(lang.text(.nothingToCopy)); return }
        do {
            let copied = try CopyService.copy(photo, files: settings.copyFiles, to: settings.copyDestination)
            let names = copied.map(\.lastPathComponent).joined(separator: ", ")
            showToast(lang.text(.copiedTo, names, settings.copyDestination.lastPathComponent))
        } catch CopyService.CopyError.destinationIsSourceFolder {
            showToast(lang.text(.copySameFolder))
        } catch {
            showToast(lang.text(.copyFailed, error.localizedDescription))
        }
    }

    // MARK: Move to Trash

    /// Where deleted files go. The system Trash, except in end-to-end runs.
    var trashMover: (URL) throws -> URL = TrashService.systemTrash
    /// The files of the last photo moved to the Trash, for Undo.
    private(set) var lastTrashed: [TrashService.Trashed] = []
    var canUndoDelete: Bool { !lastTrashed.isEmpty }

    /// Moves the photo on screen to the Trash: both files of a merged pair, the one file
    /// otherwise. The next photo takes its place.
    func deleteCurrent(confirm: Bool = true) {
        let lang = settings.language
        guard let photo = current, let folder else { return }
        let names = photo.allURLs.map(\.lastPathComponent).joined(separator: ", ")
        if confirm, settings.confirmDelete {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = lang.text(.trashConfirmTitle, photo.baseName)
            alert.informativeText = lang.text(.trashConfirmBody, names)
            alert.addButton(withTitle: lang.text(.moveToTrash))
            alert.addButton(withTitle: lang.text(.cancelButton))
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = lang.text(.dontAskAgain)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            if alert.suppressionButton?.state == .on { settings.confirmDelete = false }
        }
        do {
            lastTrashed = try TrashService.trash(photo, mover: trashMover)
        } catch {
            showToast(lang.text(.trashFailed, error.localizedDescription))
            return
        }
        let place = index
        relist(folder)
        guard !photos.isEmpty else {
            index = 0
            clearCurrent()
            showToast(lang.text(.trashedToast, names))
            return
        }
        index = min(place, photos.count - 1)
        show(index)
        showToast(lang.text(.trashedToast, names))
    }

    /// Puts the last deleted photo back where it was and shows it again.
    func undoDelete() {
        let lang = settings.language
        guard !lastTrashed.isEmpty, let folder else { return }
        do {
            try TrashService.restore(lastTrashed)
        } catch {
            showToast(lang.text(.restoreFailed, error.localizedDescription))
            return
        }
        let restored = lastTrashed.map(\.original)
        lastTrashed = []
        relist(folder)
        guard !photos.isEmpty else { return }
        let target = restored.compactMap { PhotoLibrary.index(of: $0, in: photos) }.first ?? min(index, photos.count - 1)
        index = target
        show(target)
        showToast(lang.text(.restoredToast, restored.map(\.lastPathComponent).joined(separator: ", ")))
    }

    /// Reads the folder again after files in it moved.
    private func relist(_ folder: URL) {
        photos = PhotoLibrary.photos(from: PhotoLibrary.imageFiles(in: folder), mergePairs: settings.mergePairs, showRAW: settings.pairDisplay == .raw)
        resetMetadataCache()
        prefetchQueue.cancelAllOperations()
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
