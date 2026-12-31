import FocusLensKit
import SwiftUI
import UniformTypeIdentifiers

/// The main window: photo canvas, information panel (docked or floating), filmstrip, toolbar.
struct ViewerView: View {
    @Environment(ViewerModel.self) private var model
    @State private var dropTargeted = false
    @State private var zoomPercent: Int?
    @State private var zoomHideTask: Task<Void, Never>?

    private var settings: Settings { model.settings }
    private var lang: AppLanguage { settings.language }
    static let panelWidth: CGFloat = 292

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    canvas
                    if settings.showPanel, settings.panelMode == .floating, model.current != nil {
                        FloatingPanel()
                    }
                    if model.decodeFailed {
                        VStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle").font(.system(size: 34, weight: .light))
                            Text(lang.text(.cannotDecode)).font(.system(size: 15, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(nsColor: NSColor(white: settings.photoBackground.white, alpha: 1)))
                        .accessibilityIdentifier("decodeFailed")
                    }
                    navigationArrows
                    OverlayLegend()
                    zoomBadge
                    toastView
                }
                if settings.showPanel, settings.panelMode == .docked, model.current != nil {
                    seam
                    InfoPanel()
                        .frame(width: Self.panelWidth)
                        .background(Color(nsColor: NSColor(white: settings.photoBackground.panelWhite, alpha: 1)))
                        .transition(.move(edge: .trailing))
                }
            }
            if settings.showFilmstrip, model.photos.count > 1 {
                seam
                Filmstrip()
            }
        }
        .background(Color(nsColor: NSColor(white: settings.photoBackground.white, alpha: 1)))
        .toolbarBackground(black ? AnyShapeStyle(Color.black) : AnyShapeStyle(.bar), for: .windowToolbar)
        .toolbarBackground(black ? .visible : .automatic, for: .windowToolbar)
        .navigationTitle(model.windowTitle)
        .navigationSubtitle(subtitle)
        .toolbar { toolbarContent }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in model.open(url) } }
            }
            return true
        }
        .overlay {
            if dropTargeted { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 3).padding(6) }
        }
        .preferredColorScheme(.dark)
    }

    private var subtitle: String {
        [model.positionText, model.formatBadge ?? ""].filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }

    @ViewBuilder
    private var canvas: some View {
        if model.current == nil {
            EmptyState()
        } else {
            ImageCanvas(
                content: canvasContent,
                scrollMode: settings.scrollMode, background: settings.photoBackground,
                onZoomState: { state in model.zoomReported(state) },
                onNeedsFullResolution: { model.requestFullResolution() },
                onZoomChange: { percent in showZoom(percent) },
                onNavigate: { step in if step > 0 { model.next() } else { model.previous() } }
            )
            .accessibilityIdentifier("canvas")
        }
    }

    private var black: Bool { settings.photoBackground == .black }

    /// The line between the photo and what is docked beside it. With the black look there is
    /// none: everything around the photo is one black surface.
    @ViewBuilder private var seam: some View {
        if !black { Divider() }
    }

    private var canvasContent: CanvasContent {
        var c = CanvasContent(image: model.image, pixelSize: model.imagePixelSize, photoID: model.current?.displayURL)
        if model.showFocus, let focus = model.metadata?.focus, let frame = focus.frame {
            c.focusFrame = frame
            c.focusExact = focus.precision == .exact
        }
        if model.showSharpness { c.sharpnessOverlay = model.sharpnessOverlay }
        if model.showSoft { c.softOverlay = model.softOverlay }
        if model.showHighlights { c.highlightMask = model.clipping?.highlightMask }
        if model.showShadows { c.shadowMask = model.clipping?.shadowMask }
        if settings.showGuides { c.guides = settings.guideLines }
        c.zoomCommand = model.zoomCommand
        c.photoChangeZoom = settings.photoChangeZoom
        if let frame = model.metadata?.focus?.frame, model.metadata?.focus?.precision == .exact {
            c.zoomAnchor = CGPoint(x: frame.midX, y: frame.midY)
        }
        return c
    }

    private var navigationArrows: some View {
        HStack {
            NavArrow(symbol: "chevron.left", enabled: model.index > 0, help: lang.text(.previous)) { model.previous() }
            Spacer()
            NavArrow(symbol: "chevron.right", enabled: model.index + 1 < model.photos.count, help: lang.text(.next)) { model.next() }
                .padding(.trailing, settings.showPanel && settings.panelMode == .floating ? Self.panelWidth + 18 : 0)
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        .opacity(model.photos.count > 1 ? 1 : 0)
        .allowsHitTesting(model.photos.count > 1)
    }

    /// Shows the zoom level for a moment after a gesture changes it.
    private func showZoom(_ percent: Int) {
        zoomHideTask?.cancel()
        withAnimation(.easeOut(duration: 0.12)) { zoomPercent = percent }
        zoomHideTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1100))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.35)) { zoomPercent = nil }
        }
    }

    @ViewBuilder
    private var zoomBadge: some View {
        if let zoomPercent {
            Text("\(zoomPercent)%")
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 16)
                .allowsHitTesting(false)
                .transition(.opacity)
                .accessibilityIdentifier("zoomBadge")
        }
    }

    @ViewBuilder
    private var toastView: some View {
        if let toast = model.toast {
            Text(toast)
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 18)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .accessibilityIdentifier("toast")
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        @Bindable var model = model
        @Bindable var settings = model.settings
        ToolbarItemGroup(placement: .navigation) {
            Button { model.previous() } label: { Label(lang.text(.previous), systemImage: "chevron.left") }
                .disabled(model.index == 0).help(lang.text(.previous))
            Button { model.next() } label: { Label(lang.text(.next), systemImage: "chevron.right") }
                .disabled(model.index + 1 >= model.photos.count).help(lang.text(.next))
        }
        // Three groups: what was in focus, how it was exposed, how it is shown.
        ToolbarItem(placement: .principal) {
            HStack(spacing: 8) {
                ControlGroup {
                    OverlayToggle(isOn: $model.showFocus, title: lang.text(.focusPoint), symbol: "viewfinder", key: "F")
                    OverlayToggle(isOn: $model.showSharpness, title: lang.text(.sharpness), symbol: "wand.and.rays", key: "S",
                                  busy: model.isAnalysingSharpness && model.showSharpness)
                    OverlayToggle(isOn: $model.showSoft, title: lang.text(.softAreas), symbol: "drop.halffull", key: "O",
                                  busy: model.isAnalysingSharpness && model.showSoft)
                }
                Divider().frame(height: 18)
                ControlGroup {
                    OverlayToggle(isOn: $model.showHighlights, title: lang.text(.highlights), symbol: "sun.max", key: "H")
                    OverlayToggle(isOn: $model.showShadows, title: lang.text(.shadows), symbol: "moon", key: "B")
                }
                Divider().frame(height: 18)
                GuideControl()
                ZoomControl()
                OverlayToggle(isOn: $model.showHDR, title: "HDR", symbol: nil, key: "R")
            }
            .accessibilityIdentifier("overlayToolbar")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { model.copyCurrent() } label: { Label(lang.text(.copyTo), systemImage: "square.on.square") }
                .labelStyle(.titleAndIcon)
                .help("\(lang.text(.copyTo)) \(settings.copyDestination.lastPathComponent)  (⇧⌘C)")
                .disabled(model.current == nil)
            Button { model.deleteCurrent() } label: { Label(lang.text(.moveToTrash), systemImage: "trash") }
                .help("\(lang.text(.moveToTrash))  (⌘⌫)")
                .disabled(model.current == nil)
                .accessibilityIdentifier("trashButton")
            Toggle(isOn: $settings.showPanel) { Label(lang.text(.info), systemImage: "sidebar.right") }
                .help("\(lang.text(.toggleInfo))  (⌘I)")
            SettingsLink { Label(lang.text(.settings), systemImage: "gearshape") }
                .help(lang.text(.settings))
        }
    }
}

private struct OverlayToggle: View {
    @Binding var isOn: Bool
    let title: String
    /// SF Symbol name; `nil` draws the title itself as the mark (HDR).
    let symbol: String?
    let key: String
    var labels = false
    var busy = false

    var body: some View {
        Toggle(isOn: $isOn) {
            if busy {
                ProgressView().controlSize(.small)
            } else if let symbol {
                if labels {
                    Label(title, systemImage: symbol).labelStyle(.titleAndIcon)
                } else {
                    Image(systemName: symbol).accessibilityLabel(title)
                }
            } else {
                Text(title).font(.system(size: labels ? 13 : 11, weight: .semibold))
            }
        }
        .toggleStyle(.button)
        .help("\(title)  (\(key))")
    }
}

/// Guide lines: a switch, and next to it a menu to pick the kind or open their settings.
private struct GuideControl: View {
    @Environment(ViewerModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var settings = model.settings
        let lang = settings.language
        let kind = Binding(get: { settings.guideKind }, set: { settings.chooseGuide($0) })
        HStack(spacing: 0) {
            OverlayToggle(isOn: $settings.showGuides, title: lang.text(.guides), symbol: "rectangle.split.3x3", key: "G")
                .accessibilityIdentifier("guidesToggle")
            Menu {
                Picker(lang.text(.guides), selection: kind) {
                    Text(lang.text(.guideThirds)).tag(GuideLines.Kind.thirds)
                    Text("\(lang.text(.guideGrid))  \(settings.guideColumns) × \(settings.guideRows)").tag(GuideLines.Kind.grid)
                    Text(lang.text(.guideDiagonals)).tag(GuideLines.Kind.diagonals)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Divider()
                Button(lang.text(.guideSettings)) {
                    settings.settingsTab = .interface
                    openSettings()
                }
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help(lang.text(.guides))
            .accessibilityIdentifier("guidesMenu")
        }
    }
}

/// The zoom on screen, as a toolbar button that opens a slider, presets and the choice of what
/// the zoom does when another photo comes up.
private struct ZoomControl: View {
    @Environment(ViewerModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let lang = model.settings.language
        Button { model.zoomPopoverOpen.toggle() } label: {
            HStack(spacing: 3) {
                Text("\(Int(model.zoom.percent.rounded()))%").font(.system(size: 11, weight: .semibold).monospacedDigit())
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .frame(minWidth: 46)
        }
        .help("\(lang.text(.zoom))  (Z · ⌘+ · ⌘− · ⌘0)")
        .accessibilityIdentifier("zoomButton")
        .popover(isPresented: $model.zoomPopoverOpen, arrowEdge: .bottom) {
            ZoomPopover().environment(model)
        }
    }
}

private struct ZoomPopover: View {
    @Environment(ViewerModel.self) private var model

    /// The slider runs evenly over doublings, from "fits the window" to 800 %.
    private var slider: Binding<Double> {
        let low = log(max(1, model.zoom.fitPercent)), high = log(ViewerModel.maxZoomPercent)
        return Binding(
            get: { high > low ? (log(max(1, model.zoom.percent)) - low) / (high - low) : 0 },
            set: { value in
                var percent = exp(low + value * (high - low))
                // 100 % is the one zoom worth landing on exactly.
                if abs(log(percent / 100)) < 0.04 { percent = 100 }
                model.zoom(toPercent: percent)
            })
    }

    var body: some View {
        @Bindable var settings = model.settings
        let lang = settings.language
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button { model.zoomStep(-1) } label: { Image(systemName: "minus") }
                    .buttonStyle(.borderless).help("\(lang.text(.zoomOut))  (⌘−)")
                Slider(value: slider, in: 0...1).accessibilityIdentifier("zoomSlider")
                Button { model.zoomStep(1) } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless).help("\(lang.text(.zoomIn))  (⌘+)")
                Text("\(Int(model.zoom.percent.rounded()))%")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .frame(width: 48, alignment: .trailing)
            }
            HStack(spacing: 6) {
                preset(lang.text(.fit), selected: model.zoom.isFit) { model.zoomToFit() }
                ForEach([100.0, 200, 400, 800], id: \.self) { percent in
                    preset("\(Int(percent))%", selected: !model.zoom.isFit && abs(model.zoom.percent - percent) < 0.5) {
                        if percent == 100 { model.isActualSize = true } else { model.zoom(toPercent: percent) }
                    }
                }
            }
            Divider()
            Text(lang.text(.setPhotoChangeZoom)).font(.system(size: 11)).foregroundStyle(.secondary)
            Picker(lang.text(.setPhotoChangeZoom), selection: $settings.photoChangeZoom) {
                Text(lang.text(.setPhotoChangeFit)).tag(PhotoChangeZoom.fit)
                Text(lang.text(.setPhotoChangeKeep)).tag(PhotoChangeZoom.keep)
                Text(lang.text(.setPhotoChangeFocus)).tag(PhotoChangeZoom.focus)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
        }
        .padding(14)
        .frame(width: 320)
    }

    private func preset(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.system(size: 12, weight: selected ? .semibold : .regular)).frame(maxWidth: .infinity) }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(selected ? .accentColor : nil)
    }
}

private struct NavArrow: View {
    let symbol: String
    let enabled: Bool
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 34, height: 34)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
        .opacity(enabled ? (hovering ? 1 : 0.55) : 0.15)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// The information panel floating over the photo. Drag the grabber to move it.
private struct FloatingPanel: View {
    @Environment(ViewerModel.self) private var model
    @GestureState private var drag: CGSize = .zero

    var body: some View {
        let stored = model.settings.floatingPanelOffset
        VStack(spacing: 0) {
            Capsule().fill(.secondary.opacity(0.6)).frame(width: 36, height: 4)
                .padding(.top, 7).padding(.bottom, 1)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(coordinateSpace: .global)
                        .updating($drag) { value, state, _ in state = value.translation }
                        .onEnded { value in
                            model.settings.floatingPanelOffset = CGSize(
                                width: min(0, stored.width + value.translation.width),
                                height: max(0, stored.height + value.translation.height)
                            )
                        }
                )
            InfoPanel()
        }
        .frame(width: ViewerView.panelWidth)
        .frame(maxHeight: 640)
        .fixedSize(horizontal: false, vertical: false)
        .background {
            // Over the photo the panel is frosted glass, unless black was asked for.
            if model.settings.photoBackground == .black {
                RoundedRectangle(cornerRadius: 14).fill(.black)
            } else {
                RoundedRectangle(cornerRadius: 14).fill(.ultraThinMaterial)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
        .padding(12)
        .offset(x: min(0, stored.width + drag.width), y: max(0, stored.height + drag.height))
        .accessibilityIdentifier("floatingPanel")
    }
}

private struct EmptyState: View {
    @Environment(ViewerModel.self) private var model

    var body: some View {
        let lang = model.settings.language
        VStack(spacing: 14) {
            Image(systemName: "camera.aperture").font(.system(size: 54, weight: .thin)).foregroundStyle(.secondary)
            Text(lang.text(.emptyTitle)).font(.system(size: 20, weight: .semibold))
            Text(lang.text(.emptyHint)).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(lang.text(.openFile)) { model.showOpenPanel() }.controlSize(.large).keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Explains the colours of the analysis overlays that are currently switched on.
private struct OverlayLegend: View {
    @Environment(ViewerModel.self) private var model

    var body: some View {
        let lang = model.settings.language
        let hasSensor = model.clipping?.sensorHighlightFraction != nil
        let rows = entries(lang: lang, hasSensor: hasSensor)
        if !rows.isEmpty, model.current != nil {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(rows, id: \.label) { row in
                    HStack(spacing: 7) {
                        RoundedRectangle(cornerRadius: 2.5).fill(row.color).frame(width: 11, height: 11)
                        Text(row.label).font(.system(size: 11.5, weight: .medium))
                    }
                }
            }
            .padding(.horizontal, 11).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.12)))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(14)
            .allowsHitTesting(false)
            .accessibilityIdentifier("legend")
        }
    }

    private func entries(lang: AppLanguage, hasSensor: Bool) -> [(color: Color, label: String)] {
        var rows: [(Color, String)] = []
        if model.showSharpness {
            rows.append((Color(red: 0.16, green: 1.0, blue: 0.47), lang.text(.legendSharp)))
        }
        if model.showSoft {
            rows.append((Color(red: 1.0, green: 0.20, blue: 0.67), lang.text(.legendSoft)))
        }
        if model.showHighlights {
            if hasSensor {
                rows.append((Color(red: 0.92, green: 0.12, blue: 0.18), lang.text(.highlights) + " · " + lang.text(.legendUnrecoverable)))
                rows.append((Color(red: 0.90, green: 0.59, blue: 0.08), lang.text(.highlights) + " · " + lang.text(.legendRecoverable)))
            } else {
                rows.append((Color(red: 0.90, green: 0.59, blue: 0.08), lang.text(.highlights) + " · " + lang.text(.legendRendered)))
            }
        }
        if model.showShadows {
            if hasSensor {
                rows.append((Color(red: 0.62, green: 0.25, blue: 0.98), lang.text(.shadows) + " · " + lang.text(.lostInNoise)))
                rows.append((Color(red: 0.24, green: 0.72, blue: 1.0), lang.text(.shadows) + " · " + lang.text(.legendRecoverable)))
            } else {
                rows.append((Color(red: 0.24, green: 0.72, blue: 1.0), lang.text(.shadows) + " · " + lang.text(.legendRendered)))
            }
        }
        return rows
    }
}
