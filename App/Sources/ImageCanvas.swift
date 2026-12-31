import AppKit
import FocusLensKit
import QuartzCore
import SwiftUI

/// What the canvas draws. A plain value, so SwiftUI can diff it cheaply.
struct CanvasContent {
    var image: CGImage?
    /// True pixel size of the photo (the image on screen may be a smaller rendition).
    var pixelSize: CGSize
    var photoID: URL?
    var focusFrame: CGRect?
    var focusExact = true
    var sharpnessOverlay: CGImage?
    var softOverlay: CGImage?
    var highlightMask: CGImage?
    var shadowMask: CGImage?
    /// The focus point, where 100 % lands when it is switched on from a fitted photo.
    var zoomAnchor: CGPoint?
    /// The latest zoom the app asked for; the canvas carries it out once, when its number is new.
    var zoomCommand: ZoomCommand?
    /// What happens to the zoom when another photo comes on screen.
    var photoChangeZoom: PhotoChangeZoom = .fit
    /// Composition guides to draw over the photo; `nil` draws none.
    var guides: GuideLines?
}

/// A zoom the app asks the canvas for (toolbar, menu, slider). The canvas alone holds the zoom
/// itself: two copies kept in step by callbacks is how a stale one came to overwrite a fresh one.
struct ZoomCommand: Equatable {
    enum Target: Equatable {
        case fit
        /// 100 %, centred on the focus point when coming from a fitted photo.
        case actual
        case percent(Double)
    }
    var id: Int
    var target: Target
}

/// What the canvas reports back: the zoom on screen, in percent of real pixels.
struct ZoomState: Equatable {
    var percent: Double = 100
    /// The zoom at which the whole photo fits the window: the lower limit.
    var fitPercent: Double = 100
    var isFit = true
    var isActual = false
}

/// The photo surface: a layer-backed view with pinch / scroll / drag navigation.
struct ImageCanvas: NSViewRepresentable {
    var content: CanvasContent
    var scrollMode: ScrollMode = .zoom
    var background: PhotoBackground = .gray
    /// Called (after the fact, never during a view update) whenever the zoom on screen changes.
    var onZoomState: (ZoomState) -> Void = { _ in }
    /// Called when the zoom shows more detail than the picture in `content` holds.
    var onNeedsFullResolution: () -> Void = {}
    /// Called with the zoom in percent whenever a gesture changes it.
    var onZoomChange: (Int) -> Void = { _ in }
    /// Called with -1 or +1 when the wheel asks for the previous or next photo.
    var onNavigate: (Int) -> Void = { _ in }

    func makeNSView(context: Context) -> CanvasView {
        let view = CanvasView()
        view.onZoomState = onZoomState
        // A command issued before this view existed is history, not something to carry out.
        view.lastCommand = content.zoomCommand?.id ?? 0
        view.onNeedsFullResolution = onNeedsFullResolution
        view.onZoomChange = onZoomChange
        view.onNavigate = onNavigate
        view.scrollMode = scrollMode
        view.backgroundWhite = background.white
        return view
    }

    func updateNSView(_ view: CanvasView, context: Context) {
        view.onNavigate = onNavigate
        view.scrollMode = scrollMode
        view.backgroundWhite = background.white
        view.onZoomState = onZoomState
        view.onNeedsFullResolution = onNeedsFullResolution
        view.onZoomChange = onZoomChange
        view.apply(content)
    }
}

final class CanvasView: NSView {
    var onZoomState: ((ZoomState) -> Void)?
    /// Number of the last zoom command carried out.
    var lastCommand = 0
    private var lastReported: ZoomState?
    /// Set when a new photo should be centred on its focus point, which arrives with its metadata.
    private var focusPending = false
    /// The largest zoom: one photo pixel on 8 × 8 screen pixels.
    static let maxZoom: CGFloat = 8
    var onNeedsFullResolution: (() -> Void)?
    var onZoomChange: ((Int) -> Void)?
    var onNavigate: ((Int) -> Void)?
    var scrollMode: ScrollMode = .zoom
    /// The picture resampled to the exact device pixels it covers on screen, and what it was made from.
    private var fitted: (source: CGImage, width: Int, image: CGImage)?
    private var fitWork: DispatchWorkItem?
    private var fitTarget = 0
    /// The picture and width a resample job is under way for, and a number that names the job.
    private var fitPending: (source: CGImage, width: Int)?
    private var fitRequest = 0
    private static let resampleQueue = DispatchQueue(label: "focuslens.resample", qos: .userInitiated)
    /// Scroll distance collected towards the next photo step, and when the last step happened.
    private var navigationTravel: CGFloat = 0
    private var lastNavigation = Date.distantPast

    private let contentLayer = CALayer()
    private let imageLayer = CALayer()
    private let sharpnessLayer = CALayer()
    private let softLayer = CALayer()
    private let highlightLayer = CALayer()
    private let shadowLayer = CALayer()
    private let focusLayer = CAShapeLayer()
    private let focusShadowLayer = CAShapeLayer()
    private let guideLayer = CAShapeLayer()
    private let guideShadowLayer = CAShapeLayer()
    /// Where the guide lines were last drawn, in view coordinates, for tests.
    private(set) var guideSegments: [GuideLines.Segment] = []

    /// Brightness of what surrounds the photo, 0 (black) to 1.
    var backgroundWhite: CGFloat = 0.07 {
        didSet {
            guard backgroundWhite != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.backgroundColor = NSColor(white: backgroundWhite, alpha: 1).cgColor
            CATransaction.commit()
        }
    }

    private var content = CanvasContent(pixelSize: .zero)
    /// Screen points per photo pixel. `nil` means "fit the window".
    private var scale: CGFloat?
    /// Photo point (normalised 0...1, top-left origin) shown at the view centre when zoomed.
    private var center = CGPoint(x: 0.5, y: 0.5)
    private var dragStart: (point: CGPoint, center: CGPoint)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: backgroundWhite, alpha: 1).cgColor
        layer?.masksToBounds = true
        contentLayer.anchorPoint = .zero
        layer?.addSublayer(contentLayer)
        for sub in [imageLayer, shadowLayer, highlightLayer, softLayer, sharpnessLayer] {
            sub.anchorPoint = .zero
            sub.contentsGravity = .resize
            contentLayer.addSublayer(sub)
        }
        // Analysis masks are low-resolution maps; nearest-neighbour keeps their edges honest,
        // while the sharpness map reads better smoothed.
        highlightLayer.magnificationFilter = .nearest
        shadowLayer.magnificationFilter = .nearest
        sharpnessLayer.magnificationFilter = .linear
        softLayer.magnificationFilter = .linear
        focusShadowLayer.fillColor = nil
        focusShadowLayer.strokeColor = NSColor.black.withAlphaComponent(0.55).cgColor
        focusLayer.fillColor = nil
        focusLayer.strokeColor = NSColor(red: 0.30, green: 0.95, blue: 0.60, alpha: 1).cgColor
        layer?.addSublayer(focusShadowLayer)
        layer?.addSublayer(focusLayer)
        // Guides go on top of everything: white with a dark edge, so they show on any photo.
        guideShadowLayer.fillColor = nil
        guideShadowLayer.strokeColor = NSColor.black.withAlphaComponent(0.40).cgColor
        guideLayer.fillColor = nil
        guideLayer.strokeColor = NSColor.white.withAlphaComponent(0.92).cgColor
        layer?.addSublayer(guideShadowLayer)
        layer?.addSublayer(guideLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func layout() {
        super.layout()
        relayout(animated: false)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        relayout(animated: false)
    }

    // MARK: Content

    func apply(_ new: CanvasContent) {
        let photoChanged = new.photoID != content.photoID
        content = new
        if photoChanged {
            switch new.photoChangeZoom {
            case .fit:
                scale = nil
            case .keep:
                // Same zoom, same place: `scale` and `center` are per photo pixel and per photo
                // size, so they carry over as they are.
                break
            case .focus:
                focusPending = scale != nil
            }
            if scale == nil {
                center = CGPoint(x: 0.5, y: 0.5)
                focusPending = false
            }
        }
        if focusPending, let anchor = new.zoomAnchor {
            center = anchor
            focusPending = false
        }
        if let command = new.zoomCommand, command.id != lastCommand {
            lastCommand = command.id
            perform(command.target)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let f = fitted, f.source !== new.image { fitted = nil }
        // Let the display use its extra brightness only for a picture that has highlights for it.
        setLayerHDR(new.image.map(ImageLoader.isHDR) == true)
        imageLayer.contents = fitted?.image ?? new.image
        sharpnessLayer.contents = new.sharpnessOverlay
        sharpnessLayer.isHidden = new.sharpnessOverlay == nil
        softLayer.contents = new.softOverlay
        softLayer.isHidden = new.softOverlay == nil
        highlightLayer.contents = new.highlightMask
        highlightLayer.isHidden = new.highlightMask == nil
        shadowLayer.contents = new.shadowMask
        shadowLayer.isHidden = new.shadowMask == nil
        CATransaction.commit()
        relayout(animated: false)
    }

    // MARK: Geometry

    /// Size of the photo in pixels; falls back to the rendition on screen until metadata arrives.
    private var photoSize: CGSize {
        if content.pixelSize.width > 0, content.pixelSize.height > 0 { return content.pixelSize }
        if let image = content.image { return CGSize(width: image.width, height: image.height) }
        return .zero
    }

    private var backingScale: CGFloat { window?.backingScaleFactor ?? 2 }
    /// Points per photo pixel at 100 % (one photo pixel on one device pixel).
    private var actualScale: CGFloat { 1 / backingScale }

    private var fitScale: CGFloat {
        let size = photoSize
        guard size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return 1 }
        let fit = min(bounds.width / size.width, bounds.height / size.height)
        // A photo smaller than the window is shown pixel for pixel, not blown up. Until the
        // true size is known the picture in hand may be a small preview, so that one is fitted.
        return content.pixelSize.width > 0 ? min(fit, actualScale) : fit
    }

    private var effectiveScale: CGFloat { scale ?? fitScale }
    private var isAtActualSize: Bool { abs(effectiveScale - actualScale) < 0.0001 }

    private var contentRect: CGRect {
        let size = photoSize
        let s = effectiveScale
        let w = size.width * s, h = size.height * s
        var x = bounds.midX - center.x * w
        var y = bounds.midY - center.y * h
        // Keep the photo centred on an axis where it is smaller than the window, and never let
        // it drift so far that empty space opens on an axis where it is larger.
        if w <= bounds.width { x = (bounds.width - w) / 2 } else { x = min(0, max(bounds.width - w, x)) }
        if h <= bounds.height { y = (bounds.height - h) / 2 } else { y = min(0, max(bounds.height - h, y)) }
        // Land on whole device pixels: a photo placed half a pixel off is smoothed by the
        // compositor, which costs exactly the fine detail 100 % is there to show.
        let k = backingScale
        return CGRect(x: (x * k).rounded() / k, y: (y * k).rounded() / k, width: (w * k).rounded() / k, height: (h * k).rounded() / k)
    }

    private func relayout(animated: Bool) {
        guard photoSize.width > 0 else {
            focusLayer.path = nil
            focusShadowLayer.path = nil
            guideLayer.path = nil
            guideShadowLayer.path = nil
            guideSegments = []
            return
        }
        let rect = contentRect
        // Normalise the centre so later gestures start from what is actually on screen.
        if rect.width > 0, rect.height > 0 {
            center = CGPoint(x: (bounds.midX - rect.minX) / rect.width, y: (bounds.midY - rect.minY) / rect.height)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.18)
        contentLayer.frame = rect
        let local = CGRect(origin: .zero, size: rect.size)
        for sub in [imageLayer, sharpnessLayer, softLayer, highlightLayer, shadowLayer] { sub.frame = local }
        // Past 100 % show real pixels, not a smoothed guess.
        let rendition = content.image.map { CGFloat($0.width) } ?? 1
        let magnifying = rect.width * backingScale > rendition * 1.01
        imageLayer.magnificationFilter = magnifying && effectiveScale > actualScale * 1.5 ? .nearest : .linear
        // Reduced by less than half (zoomed between fit and 100 %), plain bilinear sampling keeps
        // more detail than trilinear, which mixes in a half-size copy. Further out, trilinear
        // avoids shimmer until the exact-size copy below replaces the picture.
        imageLayer.minificationFilter = rendition < rect.width * backingScale * 2 ? .linear : .trilinear
        layoutFocus(in: rect)
        layoutGuides(in: rect)
        CATransaction.commit()
        updateRendition(for: rect)
        reportZoom()
    }

    /// Tells the app what the zoom is now. Sent on the next turn of the run loop, because this
    /// runs inside view updates, where changing the app's state is not allowed.
    private func reportZoom() {
        let actual = actualScale
        let state = ZoomState(percent: Double(effectiveScale / actual * 100), fitPercent: Double(fitScale / actual * 100),
                              isFit: scale == nil, isActual: isAtActualSize)
        guard state != lastReported else { return }
        lastReported = state
        DispatchQueue.main.async { [weak self] in
            guard let self, self.lastReported == state else { return }
            self.onZoomState?(state)
        }
    }

    /// Carries out a zoom the app asked for.
    private func perform(_ target: ZoomCommand.Target) {
        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        switch target {
        case .fit:
            zoom(to: nil, anchor: middle, animated: false, exact: true, gesture: false)
        case .actual:
            if scale == nil, let anchor = content.zoomAnchor, fitScale < actualScale {
                // Jump straight to the focus point: that is what 100 % is for.
                center = anchor
                scale = actualScale
                focusPending = false
                relayout(animated: false)
            } else {
                zoom(to: actualScale, anchor: middle, animated: false, exact: true, gesture: false)
            }
        case .percent(let percent):
            zoom(to: actualScale * CGFloat(percent) / 100, anchor: middle, animated: false, exact: true, gesture: false)
        }
    }

    /// Keeps what is on screen as sharp as the file allows.
    ///
    /// Zoomed past the picture in hand, it asks for the full-resolution one. Shown smaller than
    /// the picture in hand, it swaps in a copy resampled to the exact device pixels, because the
    /// layer's own reduction is soft. The swap follows a short pause so gestures stay fluid.
    private func updateRendition(for rect: CGRect) {
        guard let source = content.image else {
            fitWork?.cancel()
            fitWork = nil
            fitPending = nil
            fitRequest += 1
            fitted = nil
            return
        }
        let width = Int((rect.width * backingScale).rounded()), height = Int((rect.height * backingScale).rounded())
        if scale != nil, Double(width) > Double(source.width) * 1.02, CGFloat(source.width) < photoSize.width - 1 {
            DispatchQueue.main.async { [weak self] in self?.onNeedsFullResolution?() }
        }
        let reducing = width > 0 && height > 0 && Double(source.width) > Double(width) * 1.02 && width * height <= 32_000_000
        guard reducing else {
            fitWork?.cancel()
            fitWork = nil
            fitPending = nil
            fitRequest += 1
            fitTarget = 0
            if fitted != nil {
                fitted = nil
                setImageContents(source)
            }
            return
        }
        if let f = fitted, f.source === source, f.width == width { return }
        // Never stretch a smaller copy: fall back to the source until the new copy is ready.
        if let f = fitted, f.width < width {
            fitted = nil
            setImageContents(source)
        }
        // Already on its way for this very picture at this very size.
        if let p = fitPending, p.source === source, p.width == width { return }
        fitWork?.cancel()
        fitTarget = width
        fitPending = (source, width)
        fitRequest += 1
        let request = fitRequest
        // The block must not refer to its own work item: that cycle would keep the picture
        // alive for ever. A request number tells a superseded job from the current one.
        let work = DispatchWorkItem { [weak self] in
            guard let copy = ImageLoader.resampled(source, width: width, height: height) else { return }
            DispatchQueue.main.async {
                guard let self, self.fitRequest == request else { return }
                self.fitPending = nil
                self.fitWork = nil
                guard self.content.image === source else { return }
                self.fitted = (source, width, copy)
                self.setImageContents(copy)
            }
        }
        fitWork = work
        Self.resampleQueue.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func setImageContents(_ image: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = image
        CATransaction.commit()
    }

    /// Whether the layer is asking the display for HDR brightness, for tests.
    private(set) var layerWantsHDR = false
    /// Where the photo sits in the view, for tests.
    var photoRect: CGRect { contentRect }

    private func setLayerHDR(_ on: Bool) {
        layerWantsHDR = on
        // `preferredDynamicRange` only exists in the macOS 26 SDK, so Xcode 16 must not see it.
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            imageLayer.preferredDynamicRange = on ? .high : .standard
        } else {
            imageLayer.wantsExtendedDynamicRangeContent = on
        }
        #else
        imageLayer.wantsExtendedDynamicRangeContent = on
        #endif
    }
    /// Width in pixels of the picture actually on the layer, for tests.
    var layerImageWidth: Int { (imageLayer.contents as! CGImage?)?.width ?? 0 }

    private func layoutFocus(in rect: CGRect) {
        guard let frame = content.focusFrame else {
            focusLayer.path = nil
            focusShadowLayer.path = nil
            return
        }
        var box = CGRect(x: rect.minX + frame.minX * rect.width, y: rect.minY + frame.minY * rect.height,
                         width: frame.width * rect.width, height: frame.height * rect.height)
        // A tiny frame would vanish at fit size; keep it findable.
        if box.width < 14 { box = box.insetBy(dx: (box.width - 14) / 2, dy: 0) }
        if box.height < 14 { box = box.insetBy(dx: 0, dy: (box.height - 14) / 2) }
        let path = CGMutablePath()
        if content.focusExact {
            // Corner brackets, like a camera's focus frame.
            let arm = max(5, min(box.width, box.height) * 0.28)
            for (corner, dx, dy) in [(CGPoint(x: box.minX, y: box.minY), 1.0, 1.0), (CGPoint(x: box.maxX, y: box.minY), -1.0, 1.0),
                                     (CGPoint(x: box.minX, y: box.maxY), 1.0, -1.0), (CGPoint(x: box.maxX, y: box.maxY), -1.0, -1.0)] {
                path.move(to: CGPoint(x: corner.x + dx * arm, y: corner.y))
                path.addLine(to: corner)
                path.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * arm))
            }
            focusLayer.lineDashPattern = nil
        } else {
            path.addRoundedRect(in: box, cornerWidth: 6, cornerHeight: 6)
            focusLayer.lineDashPattern = [7, 5]
        }
        focusLayer.frame = bounds
        focusShadowLayer.frame = bounds
        focusLayer.path = path
        focusLayer.lineWidth = 2
        focusLayer.lineCap = .round
        focusLayer.lineJoin = .round
        focusShadowLayer.path = path
        focusShadowLayer.lineWidth = 4.5
        focusShadowLayer.lineCap = .round
        focusShadowLayer.lineDashPattern = focusLayer.lineDashPattern
    }

    /// Draws the guides over the photo's rectangle, so they follow it through zooming and
    /// panning while staying one hairline thick.
    private func layoutGuides(in rect: CGRect) {
        guard let guides = content.guides else {
            guideLayer.path = nil
            guideShadowLayer.path = nil
            guideSegments = []
            return
        }
        let k = backingScale
        let pixels = max(1, k.rounded())
        // A straight line is only crisp when its edges fall on device pixel edges: a line an odd
        // number of pixels thick runs down the middle of a pixel, an even one between two.
        func snap(_ v: CGFloat) -> CGFloat {
            pixels.truncatingRemainder(dividingBy: 2) == 1 ? ((v * k).rounded(.down) + 0.5) / k : (v * k).rounded() / k
        }
        let path = CGMutablePath()
        var drawn: [GuideLines.Segment] = []
        for segment in guides.segments {
            var a = CGPoint(x: rect.minX + segment.from.x * rect.width, y: rect.minY + segment.from.y * rect.height)
            var b = CGPoint(x: rect.minX + segment.to.x * rect.width, y: rect.minY + segment.to.y * rect.height)
            if segment.from.x == segment.to.x {
                a.x = snap(a.x)
                b.x = a.x
            } else if segment.from.y == segment.to.y {
                a.y = snap(a.y)
                b.y = a.y
            }
            path.move(to: a)
            path.addLine(to: b)
            drawn.append(GuideLines.Segment(from: a, to: b))
        }
        guideSegments = drawn
        for (shape, width) in [(guideShadowLayer, pixels + 2), (guideLayer, pixels)] {
            shape.frame = bounds
            shape.path = path
            shape.lineWidth = width / k
        }
    }
    // MARK: Zooming

    /// Changes the zoom so that the photo point under `anchor` (view coordinates) stays put.
    ///
    /// A gesture stops once at 100 % on its way past; an `exact` zoom (a preset, the slider) goes
    /// where it was told. Only a `gesture` shows the zoom badge.
    private func zoom(to newScale: CGFloat?, anchor: CGPoint, animated: Bool, exact: Bool = false, gesture: Bool = true) {
        let before = contentRect
        guard before.width > 0 else { return }
        let photoPoint = CGPoint(x: (anchor.x - before.minX) / before.width, y: (anchor.y - before.minY) / before.height)
        let minScale = fitScale, maxScale = max(actualScale * Self.maxZoom, fitScale)
        focusPending = false
        if var s = newScale {
            // Passing 100 % stops there once: it is the one size where every photo pixel is a
            // screen pixel, and landing at 97 % or 103 % by accident costs sharpness.
            let old = effectiveScale, actual = actualScale
            if !exact, abs(old - actual) > 0.0001, (old < actual) == (s >= actual) { s = actual }
            let clamped = min(max(s, minScale), maxScale)
            scale = clamped <= minScale * 1.001 ? nil : clamped
        } else {
            scale = nil
        }
        let s = effectiveScale
        let w = photoSize.width * s, h = photoSize.height * s
        // Solve for the centre that puts `photoPoint` back under the anchor.
        center = CGPoint(x: photoPoint.x + (bounds.midX - anchor.x) / w, y: photoPoint.y + (bounds.midY - anchor.y) / h)
        relayout(animated: animated)
        if gesture { onZoomChange?(zoomPercent) }
    }

    override func magnify(with event: NSEvent) {
        zoom(to: effectiveScale * (1 + event.magnification), anchor: convert(event.locationInWindow, from: nil), animated: false)
    }

    override func scrollWheel(with event: NSEvent) {
        let precise = event.hasPreciseScrollingDeltas
        let forcedZoom = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option)
        if forcedZoom || scrollMode == .zoom {
            // A wheel notch is a clear step; a trackpad or Magic Mouse reports fine-grained points.
            let factor = pow(1.0025, event.scrollingDeltaY * (precise ? 1 : 40))
            zoom(to: effectiveScale * factor, anchor: convert(event.locationInWindow, from: nil), animated: false)
            return
        }
        if scrollMode == .navigate {
            navigate(with: event)
            return
        }
        // "Does nothing": the wheel still pans a photo that is zoomed in, as any viewer does.
        guard scale != nil else { return }
        focusPending = false
        let rect = contentRect
        let k: CGFloat = precise ? 1 : 10
        center.x -= event.scrollingDeltaX * k / rect.width
        center.y -= event.scrollingDeltaY * k / rect.height
        relayout(animated: false)
    }

    /// One wheel notch, or one deliberate two-finger swipe, moves exactly one photo.
    private func navigate(with event: NSEvent) {
        let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
        guard delta != 0 else { return }
        let step: Int
        if event.hasPreciseScrollingDeltas {
            // Momentum after the fingers lift would otherwise fling through the folder.
            guard event.momentumPhase.isEmpty else { return }
            if event.phase.contains(.began) { navigationTravel = 0 }
            if (navigationTravel > 0) != (delta > 0) { navigationTravel = 0 }
            navigationTravel += delta
            guard abs(navigationTravel) >= 50, Date().timeIntervalSince(lastNavigation) > 0.18 else { return }
            step = navigationTravel > 0 ? -1 : 1
            navigationTravel = 0
        } else {
            step = delta > 0 ? -1 : 1
        }
        lastNavigation = Date()
        // Scrolling down (content moving up) goes forward, like turning pages.
        onNavigate?(step)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 {
            let point = convert(event.locationInWindow, from: nil)
            zoom(to: scale == nil ? actualScale : nil, anchor: scale == nil ? point : CGPoint(x: bounds.midX, y: bounds.midY), animated: true)
            return
        }
        dragStart = (convert(event.locationInWindow, from: nil), center)
    }

    override func mouseDragged(with event: NSEvent) {
        guard scale != nil, let start = dragStart else { return }
        focusPending = false
        let point = convert(event.locationInWindow, from: nil)
        let rect = contentRect
        center = CGPoint(x: start.center.x - (point.x - start.point.x) / rect.width,
                         y: start.center.y - (point.y - start.point.y) / rect.height)
        relayout(animated: false)
        NSCursor.closedHand.set()
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        NSCursor.arrow.set()
    }

    /// Current zoom as a percentage of real pixels, for the toolbar and tests.
    var zoomPercent: Int { Int((effectiveScale / actualScale * 100).rounded()) }
    /// The photo point at the middle of the view (0...1 from the top left), for tests.
    var viewCenter: CGPoint { center }
}
