import AppKit
import FocusLensKit
import Foundation

/// Drives the real app from a JSON script, for end-to-end tests.
///
///     FocusLens --e2e script.json [--e2e-defaults <suite>]
///
/// The script is a list of steps executed in order against the live window:
/// `open`, `wait`, `action`, `set`, `setting`, `resize`, `sleep`, `snapshot`, `state`, `quit`.
/// `snapshot` writes a PNG of the window and `state` writes a JSON description of what the app
/// believes it is showing, so a test can assert on both pixels and facts.
@MainActor
enum E2ERunner {
    nonisolated static var scriptPath: String? { argument(after: "--e2e") }
    nonisolated static var defaultsSuiteName: String? {
        argument(after: "--e2e-defaults") ?? (scriptPath != nil ? "io.github.andyuneducated.FocusLens.e2e" : nil)
    }

    nonisolated private static func argument(after flag: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func startIfRequested(model: ViewerModel) {
        guard let scriptPath else { return }
        Task { @MainActor in
            do {
                try await run(scriptPath: scriptPath, model: model)
            } catch {
                FileHandle.standardError.write(Data("E2E failed: \(error)\n".utf8))
                exit(2)
            }
        }
    }

    struct ScriptError: Error, CustomStringConvertible { let description: String }

    private static func run(scriptPath: String, model: ViewerModel) async throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: scriptPath))
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let steps = root["steps"] as? [[String: Any]] else { throw ScriptError(description: "script needs a steps array") }
        try await Task.sleep(for: .milliseconds(300))
        Monitor.shared.start()
        for (n, step) in steps.enumerated() {
            if let path = step["open"] as? String {
                model.open(URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
            } else if step["wait"] != nil {
                try await waitUntilSettled(model, step: n)
            } else if let action = step["action"] as? String {
                switch action {
                case "next": model.next()
                case "previous": model.previous()
                case "first": model.first()
                case "last": model.last()
                case "copy": model.copyCurrent()
                case "delete": model.deleteCurrent(confirm: false)
                case "undoDelete": model.undoDelete()
                case "regroup": model.regroup()
                case "resetLayout": model.settings.resetPanelLayout()
                default: throw ScriptError(description: "unknown action \(action)")
                }
            } else if let values = step["set"] as? [String: Any] {
                for (key, value) in values {
                    let on = value as? Bool ?? false
                    switch key {
                    case "showFocus": model.showFocus = on
                    case "showSharpness": model.showSharpness = on
                    case "showSoft": model.showSoft = on
                    case "showHDR": model.showHDR = on
                    case "showHighlights": model.showHighlights = on
                    case "showShadows": model.showShadows = on
                    case "isActualSize": model.isActualSize = on
                    default: throw ScriptError(description: "unknown flag \(key)")
                    }
                }
            } else if let folder = step["trashFolder"] as? String {
                // Deleted files go to this folder, not to the user's Trash.
                let trash = URL(fileURLWithPath: folder, isDirectory: true)
                model.trashMover = { url in
                    try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
                    var target = trash.appendingPathComponent(url.lastPathComponent), n = 1
                    while FileManager.default.fileExists(atPath: target.path) {
                        n += 1
                        target = trash.appendingPathComponent("\(n) \(url.lastPathComponent)")
                    }
                    try FileManager.default.moveItem(at: url, to: target)
                    return target
                }
            } else if let zoom = step["zoom"] {
                // What the toolbar's zoom control does: "fit", "in", "out", or a percentage.
                switch zoom as? String {
                case "fit": model.zoomToFit()
                case "in": model.zoomStep(1)
                case "out": model.zoomStep(-1)
                default:
                    guard let percent = (zoom as? NSNumber)?.doubleValue else { throw ScriptError(description: "unknown zoom \(zoom)") }
                    model.zoom(toPercent: percent)
                }
                try await Task.sleep(for: .milliseconds(80))
            } else if let on = step["zoomPopover"] as? Bool {
                // A popover only opens from the key window of the active app.
                if on {
                    NSApp.activate(ignoringOtherApps: true)
                    viewerWindow?.makeKeyAndOrderFront(nil)
                    try await Task.sleep(for: .milliseconds(200))
                }
                model.zoomPopoverOpen = on
                try await Task.sleep(for: .milliseconds(700))
            } else if let path = step["snapshotPopover"] as? String {
                // A popover is its own small window, attached to the viewer; give it time to appear.
                var popover: NSWindow?
                for _ in 0..<40 where popover == nil {
                    popover = (viewerWindow?.childWindows ?? []).first { $0.isVisible }
                        ?? NSApp.windows.first { $0.isVisible && $0 !== viewerWindow && String(describing: type(of: $0)).contains("Popover") }
                    if popover == nil { try await Task.sleep(for: .milliseconds(100)) }
                }
                // macOS closes a popover at once when its app is not in front, which a test run
                // cannot force while someone is using another app. Then there is nothing to
                // picture, and the harness reports the step as skipped.
                if popover == nil, !NSApp.isActive { continue }
                guard let popover else {
                    throw ScriptError(description: "no popover is open (app active: \(NSApp.isActive), window key: \(viewerWindow?.isKeyWindow ?? false), flag: \(model.zoomPopoverOpen)); windows: \(NSApp.windows.filter(\.isVisible).map { String(describing: type(of: $0)) })")
                }
                try snapshot(window: popover, to: path)
            } else if let values = step["setting"] as? [String: Any] {
                for (key, value) in values {
                    switch key {
                    case "panelMode": model.settings.panelMode = PanelMode(rawValue: value as? String ?? "") ?? .docked
                    case "showPanel": model.settings.showPanel = value as? Bool ?? true
                    case "showFilmstrip": model.settings.showFilmstrip = value as? Bool ?? true
                    case "mergePairs": model.settings.mergePairs = value as? Bool ?? true
                    case "pairDisplay": model.settings.pairDisplay = PairDisplay(rawValue: value as? String ?? "") ?? .raw
                    case "settingsTab": model.settings.settingsTab = SettingsTab(rawValue: value as? String ?? "") ?? .photos
                    case "mapLook": model.settings.mapLook = MapLook(rawValue: value as? String ?? "") ?? .satellite
                    case "photoChangeZoom": model.settings.photoChangeZoom = PhotoChangeZoom(rawValue: value as? String ?? "") ?? .fit
                    case "photoBackground": model.settings.photoBackground = PhotoBackground(rawValue: value as? String ?? "") ?? .gray
                    case "showGuides": model.settings.showGuides = value as? Bool ?? false
                    case "guideKind": model.settings.chooseGuide(GuideLines.Kind(rawValue: value as? String ?? "") ?? .thirds)
                    case "guideColumns": model.settings.setGuideGrid(columns: value as? Int ?? 4)
                    case "guideRows": model.settings.setGuideGrid(rows: value as? Int ?? 4)
                    case "scrollMode": model.settings.scrollMode = ScrollMode(rawValue: value as? String ?? "") ?? .zoom
                    case "language": model.settings.language = AppLanguage(rawValue: value as? String ?? "") ?? .system
                    case "copyFiles": model.settings.copyFiles = PairFiles(rawValue: value as? String ?? "") ?? .both
                    case "copyDestination": model.settings.copyDestinationPath = (value as? String ?? "") as String
                    case "collapsed":
                        model.settings.collapsedSections = Set((value as? [String] ?? []).compactMap(PanelSection.init(rawValue:)))
                    case "sectionOrder":
                        let order = (value as? [String] ?? []).compactMap(PanelSection.init(rawValue:))
                        model.settings.sectionOrder = order + Settings.defaultOrder.filter { !order.contains($0) }
                    default: throw ScriptError(description: "unknown setting \(key)")
                    }
                }
            } else if let size = step["resize"] as? [Double], size.count == 2, let window = viewerWindow {
                var frame = window.frame
                frame.size = CGSize(width: size[0], height: size[1])
                if let screen = window.screen ?? NSScreen.main {
                    frame.origin = CGPoint(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.maxY - frame.height - 40)
                }
                window.setFrame(frame, display: true)
            } else if step["openSettings"] != nil {
                NSApp.activate(ignoringOtherApps: true)
                // The standard Settings menu item, as the user would choose it.
                if let item = NSApp.mainMenu?.items.first?.submenu?.items.first(where: { $0.keyEquivalent == "," }),
                   let action = item.action {
                    NSApp.sendAction(action, to: item.target, from: item)
                }
                try await Task.sleep(for: .milliseconds(600))
            } else if let path = step["snapshotSettings"] as? String {
                guard let window = NSApp.windows.first(where: { $0.isVisible && $0 !== viewerWindow && $0.contentView != nil && $0.frame.width > 300 }) else {
                    throw ScriptError(description: "settings window is not open")
                }
                try snapshot(window: window, to: path)
            } else if let burst = step["burst"] as? [String: Any] {
                // Key presses at a fixed rate without waiting for anything, like a held arrow key.
                let key = burst["key"] as? String ?? "right"
                let count = burst["count"] as? Int ?? 10
                let interval = burst["intervalMs"] as? Int ?? 60
                for _ in 0..<count {
                    try press(key)
                    try await Task.sleep(for: .milliseconds(interval))
                }
            } else if let mb = step["simulateAvailableMB"] {
                model.focus.simulateAvailable((mb as? Int).map { UInt64($0) * 1_048_576 })
            } else if step["memoryPressure"] != nil {
                model.handleMemoryPressure()
            } else if step["resetMeasurements"] != nil {
                model.clearNavigationLog()
                Monitor.shared.reset()
            } else if let notches = step["scroll"] as? Int {
                // A real wheel event (line units, as a notched mouse wheel sends), delivered to the canvas.
                guard let canvas = findCanvas(viewerWindow?.contentView),
                      let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(notches), wheel2: 0, wheel3: 0),
                      let event = NSEvent(cgEvent: cg) else { throw ScriptError(description: "cannot scroll") }
                canvas.scrollWheel(with: event)
                try await Task.sleep(for: .milliseconds(60))
            } else if let key = step["key"] as? String {
                try press(key)
                try await Task.sleep(for: .milliseconds(60))
            } else if let seconds = step["sleep"] as? Double {
                try await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
            } else if step["activate"] != nil {
                // Pictures for people to look at want the window as it is in use: key, with its
                // switches in the accent colour. Waits for the system to grant it.
                for _ in 0..<40 where !(NSApp.isActive && viewerWindow?.isKeyWindow == true) {
                    NSRunningApplication.current.activate(options: [.activateAllWindows])
                    NSApp.activate(ignoringOtherApps: true)
                    viewerWindow?.makeKeyAndOrderFront(nil)
                    try await Task.sleep(for: .milliseconds(150))
                }
            } else if let path = step["snapshot"] as? String {
                try await Task.sleep(for: .milliseconds(250))
                try snapshot(to: path)
            } else if let path = step["fidelity"] as? String {
                try await Task.sleep(for: .milliseconds(250))
                try measureFidelity(model, to: path)
            } else if let path = step["state"] as? String {
                try writeState(model, to: path)
            } else if step["quit"] != nil {
                break
            } else {
                throw ScriptError(description: "step \(n) not understood: \(step)")
            }
        }
        exit(0)
    }

    /// Sends a real key-down event through the application, exercising the menu shortcuts.
    private static func press(_ key: String) throws {
        let table: [String: (String, UInt16, NSEvent.ModifierFlags)] = [
            "right": (String(UnicodeScalar(NSRightArrowFunctionKey)!), 124, [.function, .numericPad]),
            "left": (String(UnicodeScalar(NSLeftArrowFunctionKey)!), 123, [.function, .numericPad]),
            "space": (" ", 49, []),
            "f": ("f", 3, []), "s": ("s", 1, []), "o": ("o", 31, []), "r": ("r", 15, []), "h": ("h", 4, []), "d": ("d", 2, []), "b": ("b", 11, []), "z": ("z", 6, []), "g": ("g", 5, []),
            "cmd-i": ("i", 34, [.command]), "cmd-t": ("t", 17, [.command]),
            "cmd-plus": ("=", 24, [.command]), "cmd-minus": ("-", 27, [.command]), "cmd-0": ("0", 29, [.command]),
        ]
        guard let (characters, code, flags) = table[key], let window = viewerWindow,
              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                           isARepeat: false, keyCode: code) else {
            throw ScriptError(description: "cannot press \(key)")
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        NSApp.sendEvent(event)
    }

    private static var viewerWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.contains("viewer") == true } ?? NSApp.windows.first { $0.isVisible }
    }

    private static func waitUntilSettled(_ model: ViewerModel, step: Int) async throws {
        let deadline = Date().addingTimeInterval(30)
        while !model.isSettled {
            if Date() > deadline { throw ScriptError(description: "step \(step): not settled after 30 s") }
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(120))
    }

    private static func snapshot(to path: String) throws {
        guard let window = viewerWindow else { throw ScriptError(description: "no window to snapshot") }
        try snapshot(window: window, to: path)
    }

    private static func snapshot(window: NSWindow, to path: String) throws {
        guard let view = window.contentView?.superview ?? window.contentView else {
            throw ScriptError(description: "no window to snapshot")
        }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw ScriptError(description: "no bitmap") }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw ScriptError(description: "png failed") }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url)
    }

    /// Compares the pixels the window really shows with a reference rendering of the file
    /// (every pixel decoded, reduced with high-quality resampling to the same place and size).
    /// Writes how much fine detail made it to the screen and how far the tones are off.
    private static func measureFidelity(_ model: ViewerModel, to path: String) throws {
        guard let window = viewerWindow, let frameView = window.contentView?.superview ?? window.contentView,
              let canvas = findCanvas(window.contentView), let url = model.current?.displayURL,
              let photo = ImageLoader.image(of: url, maxPixel: nil) else { throw ScriptError(description: "nothing to measure") }
        frameView.layoutSubtreeIfNeeded()
        guard let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { throw ScriptError(description: "no bitmap") }
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        guard let shot = rep.cgImage else { throw ScriptError(description: "no snapshot") }
        let k = Double(shot.width) / Double(frameView.bounds.width), top = Double(window.frame.height)
        func pixels(_ r: CGRect) -> CGRect { // window points, bottom-left origin -> snapshot pixels, top-left origin
            CGRect(x: Double(r.minX) * k, y: (top - Double(r.maxY)) * k, width: Double(r.width) * k, height: Double(r.height) * k)
        }
        let photoRect = pixels(canvas.convert(canvas.photoRect, to: nil))
        // Stay clear of the navigation arrows and anything else drawn over the canvas edges.
        let region = pixels(canvas.convert(canvas.bounds, to: nil)).insetBy(dx: 240, dy: 160).intersection(photoRect.insetBy(dx: 8, dy: 8)).integral
        let w = Int(region.width), h = Int(region.height)
        guard w > 64, h > 64 else { throw ScriptError(description: "region too small to measure") }
        func luminance(_ image: CGImage, in rect: CGRect, quality: CGInterpolationQuality) -> [Float]? {
            var buffer = [UInt8](repeating: 0, count: w * h * 4)
            let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
                guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                ctx.interpolationQuality = quality
                ctx.draw(image, in: CGRect(x: rect.minX - region.minX, y: Double(h) - (rect.minY - region.minY) - rect.height, width: rect.width, height: rect.height))
                return true
            }
            guard ok else { return nil }
            return (0..<(w * h)).map { 0.299 * Float(buffer[$0 * 4]) + 0.587 * Float(buffer[$0 * 4 + 1]) + 0.114 * Float(buffer[$0 * 4 + 2]) }
        }
        func detail(_ g: [Float]) -> Double {
            var sum = 0.0
            for y in 1..<(h - 1) { for x in 1..<(w - 1) {
                let i = y * w + x
                let v = Double(4 * g[i] - g[i - 1] - g[i + 1] - g[i - w] - g[i + w])
                sum += v * v
            } }
            return (sum / Double((w - 2) * (h - 2))).squareRoot()
        }
        let whole = CGRect(x: 0, y: 0, width: shot.width, height: shot.height)
        guard let seen = luminance(shot, in: whole, quality: .none), let wanted = luminance(photo, in: photoRect, quality: .high) else {
            throw ScriptError(description: "cannot render for comparison")
        }
        var difference = 0.0
        for i in 0..<(w * h) { difference += Double(abs(seen[i] - wanted[i])) }
        // Tone is compared on 16 x 16 block averages: two good resamplers disagree pixel by
        // pixel on fine texture, but a brightness or colour shift moves whole blocks.
        var tone = 0.0, blocks = 0
        for by in stride(from: 0, to: h - 15, by: 16) { for bx in stride(from: 0, to: w - 15, by: 16) {
            var a: Float = 0, b: Float = 0
            for y in by..<(by + 16) { for x in bx..<(bx + 16) { a += seen[y * w + x]; b += wanted[y * w + x] } }
            tone += Double(abs(a - b)) / 256
            blocks += 1
        } }
        let result: [String: Any] = ["detailOnScreen": detail(seen), "detailReference": detail(wanted),
                                     "detailRatio": detail(seen) / max(0.0001, detail(wanted)),
                                     "meanDifference": difference / Double(w * h), "toneDifference": tone / Double(max(1, blocks)), "region": [w, h],
                                     "zoomPercent": canvas.zoomPercent]
        let out = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: out)
    }

    private static func findCanvas(_ view: NSView?) -> CanvasView? {
        guard let view else { return nil }
        if let canvas = view as? CanvasView { return canvas }
        for sub in view.subviews { if let hit = findCanvas(sub) { return hit } }
        return nil
    }

    private static func writeState(_ model: ViewerModel, to path: String) throws {
        var s: [String: Any] = [:]
        s["count"] = model.photos.count
        s["index"] = model.index
        s["title"] = model.windowTitle
        s["files"] = model.current?.allURLs.map(\.lastPathComponent) ?? []
        s["quality"] = model.imageQuality.rawValue
        s["decodeFailed"] = model.decodeFailed
        s["hasImage"] = model.image != nil
        if let image = model.image { s["renditionSize"] = [image.width, image.height] }
        s["pixelSize"] = [Int(model.imagePixelSize.width), Int(model.imagePixelSize.height)]
        s["zoomPercent"] = findCanvas(viewerWindow?.contentView)?.zoomPercent ?? -1
        s["hdr"] = ["enabled": model.showHDR, "shown": model.isShowingHDR, "headroom": Double(model.image?.contentHeadroom ?? 0),
                    "layerHigh": findCanvas(viewerWindow?.contentView)?.layerWantsHDR ?? false]
        if let canvas = findCanvas(viewerWindow?.contentView) {
            let r = canvas.convert(canvas.photoRect, to: nil), h = viewerWindow?.frame.height ?? 0
            // Window coordinates with a top-left origin, in points, as a snapshot is laid out.
            s["photoRectInWindow"] = [Double(r.minX), Double(h - r.maxY), Double(r.width), Double(r.height)]
        }
        if let canvas = findCanvas(viewerWindow?.contentView) { s["viewCenter"] = [Double(canvas.viewCenter.x), Double(canvas.viewCenter.y)] }
        // What the toolbar shows, which must agree with the canvas.
        s["zoom"] = ["percent": model.zoom.percent, "fitPercent": model.zoom.fitPercent, "isFit": model.zoom.isFit, "isActual": model.zoom.isActual]
        s["photoChangeZoom"] = model.settings.photoChangeZoom.rawValue
        var guides: [String: Any] = ["shown": model.settings.showGuides, "kind": model.settings.guideKind.rawValue,
                                     "columns": model.settings.guideColumns, "rows": model.settings.guideRows]
        if let canvas = findCanvas(viewerWindow?.contentView) {
            let r = canvas.photoRect
            guides["photoRect"] = [Double(r.minX), Double(r.minY), Double(r.width), Double(r.height)]
            guides["lines"] = canvas.guideSegments.map { [Double($0.from.x), Double($0.from.y), Double($0.to.x), Double($0.to.y)] }
        }
        s["guides"] = guides
        s["photoBackground"] = model.settings.photoBackground.rawValue
        s["appActive"] = NSApp.isActive && viewerWindow?.isKeyWindow == true
        if let canvas = findCanvas(viewerWindow?.contentView), let color = canvas.layer?.backgroundColor,
           let grey = color.converted(to: CGColorSpaceCreateDeviceGray(), intent: .defaultIntent, options: nil)?.components?.first {
            s["canvasBackground"] = Double(grey)
        }
        s["mapLook"] = model.settings.mapLook.rawValue
        s["pairDisplay"] = model.settings.pairDisplay.rawValue
        s["shownFile"] = model.current?.displayURL.lastPathComponent ?? ""
        s["layerImageWidth"] = findCanvas(viewerWindow?.contentView)?.layerImageWidth ?? -1
        s["backingScale"] = Double(viewerWindow?.backingScaleFactor ?? 0)
        if let canvas = findCanvas(viewerWindow?.contentView) { s["canvasSize"] = [Double(canvas.bounds.width), Double(canvas.bounds.height)] }
        s["overlays"] = ["focus": model.showFocus, "sharpness": model.showSharpness, "soft": model.showSoft, "highlights": model.showHighlights,
                         "shadows": model.showShadows, "actualSize": model.isActualSize]
        s["settings"] = ["panelMode": model.settings.panelMode.rawValue, "showPanel": model.settings.showPanel,
                         "showFilmstrip": model.settings.showFilmstrip, "mergePairs": model.settings.mergePairs,
                         "scrollMode": model.settings.scrollMode.rawValue,
                         "language": model.settings.language.rawValue,
                         "sectionOrder": model.settings.sectionOrder.map(\.rawValue),
                         "collapsed": model.settings.collapsedSections.map(\.rawValue).sorted()]
        var t: [String: Any] = ["servedFromCache": model.timings.servedFromCache]
        if let v = model.timings.firstPaint { t["firstPaintMs"] = v }
        if let v = model.timings.display { t["displayMs"] = v }
        if let v = model.timings.metadata { t["metadataMs"] = v }
        if let v = model.timings.analysis { t["analysisMs"] = v }
        s["timings"] = t
        s["listingMs"] = model.lastListingMs
        s["mapsLoaded"] = MapUsage.live
        if let start = SystemMemory.processStartDate(), let first = model.firstPictureDate {
            s["launchToFirstPictureMs"] = first.timeIntervalSince(start) * 1000
        }
        let log = model.navigationLog
        if !log.isEmpty {
            let painted = log.compactMap(\.firstPaint).sorted()
            var nav: [String: Any] = ["photos": log.count, "neverPainted": log.filter { $0.firstPaint == nil }.count,
                                      "instantFull": log.filter(\.servedFromCache).count,
                                      "instantPreview": log.filter(\.previewFromCache).count,
                                      "reachedFullQuality": log.filter { $0.display != nil }.count]
            if !painted.isEmpty {
                nav["firstPaintMedianMs"] = painted[painted.count / 2]
                nav["firstPaintP90Ms"] = painted[min(painted.count - 1, Int(Double(painted.count) * 0.9))]
                nav["firstPaintMaxMs"] = painted.last!
            }
            s["navigation"] = nav
        }
        s["monitor"] = Monitor.shared.report()
        let p = model.memoryPolicy
        s["memoryPolicy"] = ["displayCacheMB": p.displayCacheMB, "previewCacheMB": p.previewCacheMB, "previewWindow": p.previewWindow,
                             "reserveMB": p.reserveMB, "footprintLimitMB": p.footprintLimitMB,
                             "skippedForMemory": model.focus.memorySkipCount, "pressureEvents": model.memoryPressureEvents,
                             "paused": model.focus.isPaused]
        if let toast = model.toast { s["toast"] = toast }
        s["canUndoDelete"] = model.canUndoDelete
        if let m = model.metadata {
            var d: [String: Any] = [:]
            if let c = m.capture.local { d["captureTime"] = Format.dateTime(c) }
            if let o = m.capture.utcOffsetSeconds { d["utcOffsetSeconds"] = o }
            d["offsetSource"] = m.capture.offsetSource.rawValue
            if let v = m.exposure.shutterSeconds { d["shutter"] = Format.shutter(v) }
            if let v = m.exposure.fNumber { d["aperture"] = Format.aperture(v) }
            if let v = m.exposure.iso { d["iso"] = v }
            if let v = m.exposure.focalLength { d["focalLength"] = v }
            if let v = m.exposure.program { d["program"] = v.dialLetter }
            if let v = m.exposure.stabilization { d["stabilization"] = v }
            if let v = m.camera.displayName { d["camera"] = v }
            if let v = m.camera.lens { d["lens"] = v }
            if let v = m.image.bitDepth { d["bitDepth"] = v }
            d["isRAW"] = m.image.isRAW
            d["hasHDRGainMap"] = m.image.hasHDRGainMap
            d["sources"] = m.sources
            if let f = m.focus {
                var focus: [String: Any] = ["precision": f.precision.rawValue]
                if let r = f.frame { focus["frame"] = [r.minX, r.minY, r.width, r.height] }
                if let mode = f.mode { focus["mode"] = mode.rawValue }
                d["focus"] = focus
            }
            if let g = m.gps { d["gps"] = [g.latitude, g.longitude] }
            s["metadata"] = d
        }
        if let c = model.clipping {
            var clip: [String: Any] = ["highlights": c.highlightFraction, "shadows": c.shadowFraction]
            if let v = c.sensorHighlightFraction { clip["sensorHighlights"] = v }
            if let v = c.sensorShadowFraction { clip["sensorShadows"] = v }
            s["clipping"] = clip
        }
        if let map = model.sharpness {
            var sharp: [String: Any] = ["columns": map.columns, "rows": map.rows]
            if let d = model.detailAtFocus { sharp["detailAtFocus"] = Double(d) }
            if let p = map.peak { sharp["peak"] = Double(p) }
            sharp["texturedFraction"] = map.texturedFraction
            if let f = map.softFraction { sharp["softFraction"] = f }
            sharp["softOverlayShown"] = model.showSoft && model.softOverlay != nil
            if let r = map.sharpestRegion() { sharp["sharpestRegion"] = [r.minX, r.minY, r.width, r.height] }
            s["sharpness"] = sharp
        }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: s, options: [.prettyPrinted, .sortedKeys]).write(to: url)
    }
}

/// Samples memory and main-thread responsiveness while a script runs.
final class Monitor: @unchecked Sendable {
    static let shared = Monitor()
    private let queue = DispatchQueue(label: "focuslens.e2e.monitor", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var peakFootprint: UInt64 = 0
    private var minAvailable: UInt64 = .max
    private var worstStallMs: Double = 0
    private var stallsOver50 = 0
    private var stallsOver100 = 0
    private var pingOutstanding = false
    private var cpuAtReset = Monitor.cpuSeconds()
    private var wallAtReset = Date()

    func start() {
        queue.async {
            guard self.timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(10))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
        }
    }

    func reset() {
        queue.sync {
            peakFootprint = 0; minAvailable = .max; worstStallMs = 0; stallsOver50 = 0; stallsOver100 = 0
            cpuAtReset = Monitor.cpuSeconds(); wallAtReset = Date()
        }
    }

    private func tick() {
        peakFootprint = max(peakFootprint, SystemMemory.processFootprintBytes())
        minAvailable = min(minAvailable, SystemMemory.availableBytes())
        // How long does the main thread take to answer? A long answer is a visible hitch.
        guard !pingOutstanding else { return }
        pingOutstanding = true
        let sent = Date()
        DispatchQueue.main.async {
            let delay = Date().timeIntervalSince(sent) * 1000
            self.queue.async {
                self.pingOutstanding = false
                self.worstStallMs = max(self.worstStallMs, delay)
                if delay > 50 { self.stallsOver50 += 1 }
                if delay > 100 { self.stallsOver100 += 1 }
            }
        }
    }

    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6 + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
    }

    func report() -> [String: Any] {
        queue.sync {
            let wall = max(0.001, Date().timeIntervalSince(wallAtReset))
            return [
                "peakFootprintMB": Double(peakFootprint) / 1_048_576,
                "minAvailableMB": minAvailable == .max ? -1 : Double(minAvailable) / 1_048_576,
                "worstMainThreadStallMs": worstStallMs, "stallsOver50ms": stallsOver50, "stallsOver100ms": stallsOver100,
                "cpuSeconds": Monitor.cpuSeconds() - cpuAtReset, "wallSeconds": wall,
                "averageCores": (Monitor.cpuSeconds() - cpuAtReset) / wall,
                "physicalMemoryGB": Double(SystemMemory.physicalBytes) / 1_073_741_824,
            ]
        }
    }
}
