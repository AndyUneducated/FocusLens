import FocusLensKit
import MapKit
import SwiftUI
import UniformTypeIdentifiers

/// The information panel. The same view is used docked at the side and floating over the photo.
struct InfoPanel: View {
    @Environment(ViewerModel.self) private var model
    @State private var dragging: PanelSection?

    private var settings: Settings { model.settings }
    private var lang: AppLanguage { settings.language }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(visibleSections) { section in
                    SectionContainer(
                        section: section,
                        title: title(section),
                        badge: badge(section),
                        summary: summary(section),
                        isCollapsed: settings.collapsedSections.contains(section),
                        isFirst: section == visibleSections.first,
                        dragging: $dragging
                    ) {
                        content(section)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
        .scrollIndicators(.never)
    }

    private var visibleSections: [PanelSection] {
        settings.sectionOrder.filter { section in
            switch section {
            case .location: return model.metadata?.gps != nil
            default: return true
            }
        }
    }

    // MARK: Titles, badges, collapsed summaries

    private func title(_ s: PanelSection) -> String {
        switch s {
        case .time: return lang.text(.secTime)
        case .exposure: return lang.text(.secExposure)
        case .focus: return lang.text(.secFocus)
        case .histogram: return lang.text(.secHistogram)
        case .device: return lang.text(.secDevice)
        case .pixels: return lang.text(.secPixels)
        case .color: return lang.text(.secColor)
        case .file: return lang.text(.secFile)
        case .location: return lang.text(.secLocation)
        }
    }

    private func badge(_ s: PanelSection) -> String? {
        s == .exposure ? model.metadata?.exposure.program?.dialLetter : nil
    }

    private func summary(_ s: PanelSection) -> String {
        guard let m = model.metadata else { return "" }
        switch s {
        case .time:
            return m.capture.local.map(Format.dateTime) ?? "—"
        case .exposure:
            var parts: [String] = []
            if let v = m.exposure.shutterSeconds { parts.append(Format.shutter(v)) }
            if let v = m.exposure.fNumber { parts.append(Format.aperture(v)) }
            if let v = m.exposure.iso { parts.append("ISO \(v)") }
            if let v = m.exposure.focalLength { parts.append(Format.focal(v) + "mm") }
            return parts.joined(separator: "  ")
        case .focus:
            guard let frame = m.focus?.frame else { return "—" }
            return Format.position(CGPoint(x: frame.midX, y: frame.midY), language: lang)
        case .histogram:
            guard let c = model.clipping else { return "" }
            return "▲ \(Format.percent(c.sensorHighlightFraction ?? c.highlightFraction))  ▼ \(Format.percent(c.shadowFraction))"
        case .device:
            return m.camera.model ?? m.camera.make ?? "—"
        case .pixels:
            guard let w = m.image.pixelWidth, let h = m.image.pixelHeight else { return "—" }
            return "\(w) × \(h)"
        case .color:
            return colorSummary(m)
        case .file:
            return m.files.map { Format.bytes($0.byteSize) }.joined(separator: " + ")
        case .location:
            return m.gps.map(Format.coordinate) ?? "—"
        }
    }

    private func colorSummary(_ m: PhotoMetadata) -> String {
        var parts: [String] = []
        if let depth = m.image.bitDepth { parts.append("\(depth)-bit") }
        if m.image.isRAW { parts.append("RAW") }
        if m.image.hasHDRGainMap { parts.append("HDR") }
        return parts.joined(separator: " · ")
    }

    // MARK: Section bodies

    @ViewBuilder
    private func content(_ s: PanelSection) -> some View {
        if let m = model.metadata {
            switch s {
            case .time: TimeSection(capture: m.capture, lang: lang)
            case .exposure: ExposureSection(exposure: m.exposure, lang: lang)
            case .focus: FocusSection(focus: m.focus, detail: model.detailAtFocus, peak: model.sharpness?.peak, soft: model.sharpness?.softFraction, analysed: model.sharpness != nil, lang: lang)
            case .histogram: HistogramSection(histogram: model.histogram, clipping: model.clipping, hasRAW: model.current?.rawURL != nil,
                                              analysingSensor: model.isAnalysingSensor, lang: lang)
            case .device:
                VStack(alignment: .leading, spacing: 5) {
                    KeyValueRow(key: lang.text(.camera), value: m.camera.displayName)
                    KeyValueRow(key: lang.text(.lens), value: m.camera.lens)
                    KeyValueRow(key: lang.text(m.camera.softwareIsEditor ? .editingSoftware : .software), value: m.camera.software)
                }
            case .pixels:
                VStack(alignment: .leading, spacing: 5) {
                    if let w = m.image.pixelWidth, let h = m.image.pixelHeight {
                        Text(verbatim: "\(w) × \(h)").font(.system(size: 17, weight: .semibold).monospacedDigit())
                        HStack(spacing: 6) {
                            if let mp = m.image.megapixels { Text(String(format: "%.1f %@", mp, lang.text(.megapixels))) }
                            Text("·")
                            Text(lang.text(w == h ? .orientationSquare : (w > h ? .orientationLandscape : .orientationPortrait)))
                        }
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
            case .color:
                VStack(alignment: .leading, spacing: 5) {
                    KeyValueRow(key: lang.text(.bitDepth), value: m.image.bitDepth.map { "\($0)-bit" })
                    KeyValueRow(key: lang.text(.profile), value: m.image.colorProfile)
                    KeyValueRow(key: lang.text(.rawBacked), value: lang.text(m.image.isRAW ? .yes : .no))
                    KeyValueRow(key: lang.text(.hdrGainMap), value: lang.text(m.image.hasHDRGainMap ? .yes : .no))
                    if m.image.hasHDRGainMap || model.isShowingHDR {
                        KeyValueRow(key: lang.text(.hdrDisplay), value: lang.text(model.isShowingHDR ? .hdrShown : .hdrNotShown))
                    }
                }
            case .file:
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(m.files, id: \.name) { file in
                        HStack(alignment: .firstTextBaseline) {
                            Text(file.name).font(.system(size: 12, weight: .medium)).textSelection(.enabled)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(Format.bytes(file.byteSize)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    if let folder = model.current?.displayURL.deletingLastPathComponent() {
                        Text(folder.path(percentEncoded: false)).font(.system(size: 11)).foregroundStyle(.tertiary)
                            .lineLimit(2).truncationMode(.head).textSelection(.enabled)
                    }
                }
            case .location:
                if let gps = m.gps { LocationSection(gps: gps, lang: lang, look: model.settings.mapLook) }
            }
        } else if s == .time {
            Text("—").font(.system(size: 20, weight: .semibold)).foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Section chrome

/// A collapsible, draggable section: header (chevron, title, badge, summary) and body.
private struct SectionContainer<Content: View>: View {
    @Environment(ViewerModel.self) private var model
    let section: PanelSection
    let title: String
    let badge: String?
    let summary: String
    let isCollapsed: Bool
    let isFirst: Bool
    @Binding var dragging: PanelSection?
    @ViewBuilder var content: Content

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isFirst { Divider().opacity(0.6) }
            header
            if !isCollapsed {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .opacity(dragging == section ? 0.35 : 1)
        .onDrop(of: [.text], delegate: SectionDropDelegate(target: section, settings: model.settings, dragging: $dragging))
        .accessibilityIdentifier("section.\(section.rawValue)")
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                .frame(width: 10)
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .kerning(0.4)
            if let badge {
                Text(badge)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.7), lineWidth: 1))
            }
            Spacer(minLength: 6)
            if isCollapsed {
                Text(summary)
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(1).truncationMode(.middle)
            } else if hovering {
                Image(systemName: "line.3.horizontal").font(.system(size: 9)).foregroundStyle(.tertiary)
            }
        }
        .padding(.top, 10).padding(.bottom, isCollapsed ? 10 : 8)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            withAnimation(.easeOut(duration: 0.16)) {
                if isCollapsed { model.settings.collapsedSections.remove(section) } else { model.settings.collapsedSections.insert(section) }
            }
        }
        .onDrag {
            dragging = section
            // The provider is released when the drag session ends, wherever the drop happened,
            // so a drag released outside the panel still clears the dimmed state.
            let provider = DragProvider(object: section.rawValue as NSString)
            provider.onEnd = { [binding = $dragging] in
                DispatchQueue.main.async { binding.wrappedValue = nil }
            }
            return provider
        }
    }
}

/// An item provider that reports when the drag session lets go of it.
private final class DragProvider: NSItemProvider {
    var onEnd: (() -> Void)?
    deinit { onEnd?() }
}

/// Reorders sections live while one is dragged over another.
private struct SectionDropDelegate: DropDelegate {
    let target: PanelSection
    let settings: Settings
    @Binding var dragging: PanelSection?

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target,
              let from = settings.sectionOrder.firstIndex(of: dragging),
              let to = settings.sectionOrder.firstIndex(of: target) else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            if from < to { settings.move(dragging, after: target) } else { settings.move(dragging, before: target) }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }

    func dropExited(info: DropInfo) {}
}

struct KeyValueRow: View {
    let key: String
    let value: String?

    var body: some View {
        if let value, !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(key).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(verbatim: value).font(.system(size: 12, weight: .medium)).multilineTextAlignment(.trailing)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }
}

// MARK: - Sections

private struct TimeSection: View {
    let capture: CaptureTime
    let lang: AppLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let local = capture.local {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Format.date(local))
                    Text(Format.time(local))
                }
                .font(.system(size: 21, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7)
                .textSelection(.enabled)
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                Text(lang.text(.unknownTime)).font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
            }
        }
    }

    private var detail: String {
        var parts: [String] = []
        if let weekday = Format.weekday(capture, locale: lang.locale) { parts.append(weekday) }
        if let offset = capture.utcOffsetSeconds {
            var text = Format.utcOffset(offset)
            switch capture.offsetSource {
            case .gps: text += " (\(lang.text(.zoneFromGPS)))"
            case .pairedFile: text += " (\(lang.text(.zoneFromPair)))"
            default: break
            }
            parts.append(text)
        } else {
            parts.append(lang.text(.timeZoneUnknown))
        }
        return parts.joined(separator: " · ")
    }
}

/// The four exposure values in large type. No colour coding: the hand-holding note only appears
/// when the pointer rests on the shutter value.
private struct ExposureSection: View {
    let exposure: Exposure
    let lang: AppLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    BigValue(label: lang.text(.shutter), value: exposure.shutterSeconds.map(Format.shutter), unit: "s")
                        .help(shutterHelp)
                    BigValue(label: lang.text(.aperture), value: exposure.fNumber.map(Format.aperture), unit: nil)
                }
                GridRow {
                    BigValue(label: lang.text(.iso), value: exposure.iso.map(String.init), unit: nil)
                    BigValue(label: lang.text(.focalLength), value: exposure.focalLength.map(Format.focal), unit: "mm")
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                if let equiv = exposure.focalLength35mm, let real = exposure.focalLength, abs(equiv - real) > 0.5 {
                    KeyValueRow(key: lang.text(.equivalent), value: Format.focal(equiv) + " mm")
                }
                KeyValueRow(key: lang.text(.exposureBias), value: exposure.biasEV.map(Format.bias))
                KeyValueRow(key: lang.text(.metering), value: exposure.metering.map(meteringText))
                KeyValueRow(key: lang.text(.stabilization), value: exposure.stabilization.map { lang.text($0 ? .on : .off) })
                if exposure.flashFired == true { KeyValueRow(key: lang.text(.flash), value: lang.text(.fired)) }
            }
        }
    }

    private var shutterHelp: String {
        guard let safe = exposure.safeShutterSeconds, let slow = exposure.isShutterBelowSafe else {
            return lang.text(.safeShutterUnknown)
        }
        return lang.text(slow ? .safeShutterSlow : .safeShutterOK, Format.shutterWithUnit(safe))
    }

    private func meteringText(_ m: Exposure.Metering) -> String {
        switch m {
        case .average: return lang.text(.meterAverage)
        case .centerWeighted: return lang.text(.meterCenter)
        case .spot: return lang.text(.meterSpot)
        case .multiSpot: return lang.text(.meterMultiSpot)
        case .pattern: return lang.text(.meterPattern)
        case .partial: return lang.text(.meterPartial)
        case .other: return lang.text(.meterOther)
        }
    }
}

private struct BigValue: View {
    let label: String
    let value: String?
    let unit: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value ?? "—")
                    .font(.system(size: 27, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(value == nil ? .tertiary : .primary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                if let unit, value != nil {
                    Text(unit).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct FocusSection: View {
    let focus: FocusInfo?
    let detail: Float?
    let peak: Float?
    let soft: Double?
    let analysed: Bool
    let lang: AppLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(focus?.frame == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color(red: 0.30, green: 0.95, blue: 0.60)))
                Text(status).font(.system(size: 12.5, weight: .medium))
            }
            if let frame = focus?.frame {
                KeyValueRow(key: lang.text(.focusPosition),
                            value: "\(Format.position(CGPoint(x: frame.midX, y: frame.midY), language: lang))  (\(Int((frame.midX * 100).rounded()))%, \(Int((frame.midY * 100).rounded()))%)")
            }
            KeyValueRow(key: lang.text(.focusMode), value: focus?.mode.map(modeText))
            KeyValueRow(key: lang.text(.focusArea), value: focus?.areaMode.map(areaText))
            KeyValueRow(key: lang.text(.tracking), value: focus?.tracking.map { lang.text($0 ? .on : .off) })
            if analysed {
                if focus?.frame != nil {
                    KeyValueRow(key: lang.text(.detailAtFocus), value: detail.map { "\(Int(($0 * 100).rounded()))%" } ?? lang.text(.noTexture))
                        .help(lang.text(.sharpnessHelp))
                }
                KeyValueRow(key: lang.text(.sharpestAreas), value: peak.map { "\(Int(($0 * 100).rounded()))%" } ?? lang.text(.noTexture))
                    .help(lang.text(.sharpnessHelp))
                KeyValueRow(key: lang.text(.softShare), value: soft.map { "\(Int(($0 * 100).rounded()))%" } ?? lang.text(.noTexture))
                    .help(lang.text(.sharpnessHelp))
                if focus?.frame != nil, let detail {
                    KeyValueRow(key: lang.text(.focusCheck),
                                value: lang.text(detail >= 0.55 ? .focusSharp : detail >= SharpnessMap.softThreshold ? .focusSlightlySoft : .focusSoft))
                        .help(lang.text(.sharpnessHelp))
                }
            }
        }
    }

    private var icon: String {
        guard let focus, focus.frame != nil else { return "viewfinder.trianglebadge.exclamationmark" }
        return focus.precision == .exact ? "viewfinder" : "viewfinder.circle"
    }

    private var status: String {
        guard let focus, focus.frame != nil else { return lang.text(.focusNone) }
        return lang.text(focus.precision == .exact ? .focusExact : .focusApproximate)
    }

    private func modeText(_ m: FocusInfo.Mode) -> String {
        switch m {
        case .manual: return lang.text(.modeManual)
        case .single: return lang.text(.modeSingle)
        case .continuous: return lang.text(.modeContinuous)
        case .automatic: return lang.text(.modeAutomatic)
        case .directManual: return lang.text(.modeDirectManual)
        }
    }

    private func areaText(_ a: FocusInfo.AreaMode) -> String {
        switch a {
        case .wide: return lang.text(.areaWide)
        case .center: return lang.text(.areaCenter)
        case .flexibleSpot: return lang.text(.areaFlexibleSpot)
        case .zone: return lang.text(.areaZone)
        case .expandedFlexibleSpot: return lang.text(.areaExpandedSpot)
        case .tracking: return lang.text(.tracking)
        }
    }
}

private struct HistogramSection: View {
    let histogram: Histogram?
    let clipping: ClippingResult?
    let hasRAW: Bool
    let analysingSensor: Bool
    let lang: AppLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HistogramView(histogram: histogram)
                .frame(height: 64)
                .background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.28)))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            if let c = clipping {
                VStack(alignment: .leading, spacing: 4) {
                    ClipRow(color: Color(red: 0.90, green: 0.59, blue: 0.08), label: lang.text(.clippedHighlights), value: Format.percent(c.highlightFraction))
                    if let lost = c.sensorHighlightFraction {
                        ClipRow(color: Color(red: 0.92, green: 0.12, blue: 0.18), label: lang.text(.sensorClipped), value: Format.percent(lost))
                    } else if hasRAW, analysingSensor {
                        ClipRow(color: Color(red: 0.92, green: 0.12, blue: 0.18), label: lang.text(.sensorClipped), value: lang.text(.analysing))
                    }
                    ClipRow(color: Color(red: 0.24, green: 0.72, blue: 1.0), label: lang.text(.clippedShadows), value: Format.percent(c.shadowFraction))
                    if let lost = c.sensorShadowFraction {
                        ClipRow(color: Color(red: 0.62, green: 0.25, blue: 0.98), label: lang.text(.lostInNoise), value: Format.percent(lost))
                    }
                }
            }
        }
    }
}

private struct ClipRow: View {
    let color: Color
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value).font(.system(size: 12, weight: .medium).monospacedDigit())
        }
    }
}

struct HistogramView: View {
    let histogram: Histogram?

    var body: some View {
        Canvas { context, size in
            guard let histogram, histogram.pixelCount > 0 else { return }
            func path(_ bins: [Int], closed: Bool) -> Path {
                let values = histogram.normalized(bins)
                var p = Path()
                if closed { p.move(to: CGPoint(x: 0, y: size.height)) }
                for (i, v) in values.enumerated() {
                    let point = CGPoint(x: CGFloat(i) / 255 * size.width, y: size.height - CGFloat(v) * (size.height - 3))
                    if i == 0, !closed { p.move(to: point) } else { p.addLine(to: point) }
                }
                if closed {
                    p.addLine(to: CGPoint(x: size.width, y: size.height))
                    p.closeSubpath()
                }
                return p
            }
            context.blendMode = .plusLighter
            context.fill(path(histogram.red, closed: true), with: .color(Color(red: 1, green: 0.25, blue: 0.25).opacity(0.55)))
            context.fill(path(histogram.green, closed: true), with: .color(Color(red: 0.25, green: 0.9, blue: 0.35).opacity(0.5)))
            context.fill(path(histogram.blue, closed: true), with: .color(Color(red: 0.3, green: 0.5, blue: 1).opacity(0.6)))
            context.blendMode = .normal
            context.stroke(path(histogram.luma, closed: false), with: .color(.white.opacity(0.9)), lineWidth: 1)
        }
        .accessibilityLabel("Histogram")
    }
}

/// Counts live map views, so tests can tell whether the map engine is loaded.
@MainActor
enum MapUsage {
    static var live = 0
}

private struct LocationSection: View {
    let gps: GPSInfo
    let lang: AppLanguage
    let look: MapLook
    @State private var onScreen = false

    private var style: MapStyle {
        switch look {
        case .satellite: return .imagery(elevation: .flat)
        case .hybrid: return .hybrid(elevation: .flat)
        case .standard: return .standard(elevation: .flat)
        }
    }

    var body: some View {
        let coordinate = CLLocationCoordinate2D(latitude: gps.latitude, longitude: gps.longitude)
        VStack(alignment: .leading, spacing: 7) {
            // The map engine holds a few hundred megabytes while it exists, so it is only created
            // while this section is expanded and actually on screen, and released when it is not.
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.28))
                if onScreen {
                    Map(initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 2500, longitudinalMeters: 2500))) {
                        Marker("", coordinate: coordinate)
                    }
                    .id("\(gps.latitude),\(gps.longitude)")
                    .mapStyle(style)
                    .onAppear { MapUsage.live += 1 }
                    .onDisappear { MapUsage.live -= 1 }
                } else {
                    Image(systemName: "mappin.and.ellipse").font(.system(size: 20)).foregroundStyle(.tertiary)
                }
            }
            .frame(height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .onScrollVisibilityChange(threshold: 0.05) { visible in onScreen = visible }
            Text(Format.coordinate(gps)).font(.system(size: 12, weight: .medium).monospacedDigit()).textSelection(.enabled)
            KeyValueRow(key: lang.text(.altitude), value: gps.altitude.map { String(format: "%.0f m", $0) })
            KeyValueRow(key: lang.text(.heading), value: gps.direction.map { String(format: "%.0f°", $0) })
            Button(lang.text(.openInMaps)) {
                let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
                item.openInMaps()
            }
            .buttonStyle(.link).font(.system(size: 12))
        }
    }
}
