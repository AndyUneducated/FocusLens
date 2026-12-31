import FocusLensKit
import Foundation
import Observation

/// The sections of the information panel. The raw value is what gets persisted.
enum PanelSection: String, CaseIterable, Identifiable, Codable {
    case time, exposure, focus, histogram, device, pixels, color, file, location
    var id: String { rawValue }
}

enum PanelMode: String, CaseIterable, Identifiable {
    case docked, floating
    var id: String { rawValue }
}

/// The pages of the Settings window.
enum SettingsTab: String, CaseIterable, Identifiable {
    case photos, interface, controls, general
    var id: String { rawValue }
}

/// Which file of a merged RAW + rendered pair is put on screen.
enum PairDisplay: String, CaseIterable, Identifiable {
    /// The RAW file, developed: the most detail and highlight range.
    case raw
    /// The camera's own HEIF or JPEG: the colours as shot.
    case rendered
    var id: String { rawValue }
}

/// How the map in the Location section is drawn.
enum MapLook: String, CaseIterable, Identifiable {
    case satellite, hybrid, standard
    var id: String { rawValue }
}

/// The window's look: what surrounds the photo, and with it the panel, filmstrip and toolbar.
enum PhotoBackground: String, CaseIterable, Identifiable {
    /// Near-black grey: the edge of a dark photo stays visible.
    case gray
    /// Pure black: nothing but the photo gives off light.
    case black
    var id: String { rawValue }
    var white: CGFloat { self == .black ? 0 : 0.07 }
    /// The info panel goes with it: a shade lighter than the grey, or black with the black.
    var panelWhite: CGFloat { self == .black ? 0 : 0.115 }
    var stripWhite: CGFloat { self == .black ? 0 : 0.10 }
}

/// What turning the mouse wheel (or a two-finger scroll) over the photo does.
enum ScrollMode: String, CaseIterable, Identifiable {
    /// Nothing, except panning a photo that is already zoomed in.
    case none
    /// Zoom in and out around the pointer.
    case zoom
    /// Move to the previous or next photo.
    case navigate
    var id: String { rawValue }
}

/// What happens to the zoom when another photo comes on screen.
enum PhotoChangeZoom: String, CaseIterable, Identifiable {
    /// Every photo starts fitted to the window.
    case fit
    /// The next photo is shown at the same zoom and the same place.
    case keep
    /// The next photo is shown at the same zoom, centred on its own focus point.
    case focus
    var id: String { rawValue }
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case system, english, chinese
    var id: String { rawValue }

    /// The language strings are actually shown in.
    var resolved: AppLanguage {
        guard self == .system else { return self }
        let preferred = Locale.preferredLanguages.first ?? "en"
        return preferred.hasPrefix("zh") ? .chinese : .english
    }
}

/// User preferences, persisted in the app's own defaults domain (never next to the photos).
@Observable
final class Settings {
    private let defaults: UserDefaults

    var panelMode: PanelMode { didSet { defaults.set(panelMode.rawValue, forKey: "panelMode") } }
    var showPanel: Bool { didSet { defaults.set(showPanel, forKey: "showPanel") } }
    var showFilmstrip: Bool { didSet { defaults.set(showFilmstrip, forKey: "showFilmstrip") } }
    var mergePairs: Bool { didSet { defaults.set(mergePairs, forKey: "mergePairs"); if mergePairs != oldValue { onGroupingChange?() } } }
    /// Called when a setting that decides how files are grouped into photos changes. The list of
    /// photos follows the setting itself, whoever changed it, not one particular switch.
    @ObservationIgnored var onGroupingChange: (() -> Void)?
    /// Show HDR photos with their highlights above SDR white, on displays that can.
    var showHDR: Bool { didSet { defaults.set(showHDR, forKey: "showHDR") } }
    var scrollMode: ScrollMode { didSet { defaults.set(scrollMode.rawValue, forKey: "scrollMode") } }
    /// Which files of a merged pair Copy To takes.
    var copyFiles: PairFiles { didSet { defaults.set(copyFiles.rawValue, forKey: "copyFiles") } }
    /// Ask before moving a photo to the Trash.
    var confirmDelete: Bool { didSet { defaults.set(confirmDelete, forKey: "confirmDelete") } }
    var photoChangeZoom: PhotoChangeZoom { didSet { defaults.set(photoChangeZoom.rawValue, forKey: "photoChangeZoom") } }
    /// Composition guides over the photo: whether they show, which kind, and the grid's parts.
    var showGuides: Bool { didSet { defaults.set(showGuides, forKey: "showGuides") } }
    var guideKind: GuideLines.Kind { didSet { defaults.set(guideKind.rawValue, forKey: "guideKind") } }
    var guideColumns: Int { didSet { defaults.set(guideColumns, forKey: "guideColumns") } }
    var guideRows: Int { didSet { defaults.set(guideRows, forKey: "guideRows") } }
    /// The Settings page in front; not remembered between launches.
    var settingsTab: SettingsTab = .photos
    var pairDisplay: PairDisplay { didSet { defaults.set(pairDisplay.rawValue, forKey: "pairDisplay"); if pairDisplay != oldValue { onGroupingChange?() } } }
    var mapLook: MapLook { didSet { defaults.set(mapLook.rawValue, forKey: "mapLook") } }
    var photoBackground: PhotoBackground { didSet { defaults.set(photoBackground.rawValue, forKey: "photoBackground") } }
    var language: AppLanguage { didSet { defaults.set(language.rawValue, forKey: "language") } }
    var copyDestinationPath: String { didSet { defaults.set(copyDestinationPath, forKey: "copyDestination") } }
    var sectionOrder: [PanelSection] { didSet { defaults.set(sectionOrder.map(\.rawValue), forKey: "sectionOrder") } }
    var collapsedSections: Set<PanelSection> {
        didSet { defaults.set(collapsedSections.map(\.rawValue).sorted(), forKey: "collapsedSections") }
    }
    var floatingPanelOffset: CGSize {
        didSet { defaults.set([floatingPanelOffset.width, floatingPanelOffset.height], forKey: "floatingPanelOffset") }
    }

    static let defaultOrder: [PanelSection] = [.time, .exposure, .focus, .histogram, .device, .pixels, .color, .file, .location]
    static let defaultCollapsed: Set<PanelSection> = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        panelMode = PanelMode(rawValue: defaults.string(forKey: "panelMode") ?? "") ?? .docked
        showPanel = defaults.object(forKey: "showPanel") as? Bool ?? true
        showFilmstrip = defaults.object(forKey: "showFilmstrip") as? Bool ?? true
        mergePairs = defaults.object(forKey: "mergePairs") as? Bool ?? true
        showHDR = defaults.object(forKey: "showHDR") as? Bool ?? true
        scrollMode = ScrollMode(rawValue: defaults.string(forKey: "scrollMode") ?? "") ?? .zoom
        copyFiles = PairFiles(rawValue: defaults.string(forKey: "copyFiles") ?? "") ?? .both
        confirmDelete = defaults.object(forKey: "confirmDelete") as? Bool ?? true
        photoChangeZoom = PhotoChangeZoom(rawValue: defaults.string(forKey: "photoChangeZoom") ?? "") ?? .fit
        showGuides = defaults.object(forKey: "showGuides") as? Bool ?? false
        guideKind = GuideLines.Kind(rawValue: defaults.string(forKey: "guideKind") ?? "") ?? .thirds
        guideColumns = GuideLines.clamp(defaults.object(forKey: "guideColumns") as? Int ?? 4)
        guideRows = GuideLines.clamp(defaults.object(forKey: "guideRows") as? Int ?? 4)
        pairDisplay = PairDisplay(rawValue: defaults.string(forKey: "pairDisplay") ?? "") ?? .raw
        mapLook = MapLook(rawValue: defaults.string(forKey: "mapLook") ?? "") ?? .satellite
        photoBackground = PhotoBackground(rawValue: defaults.string(forKey: "photoBackground") ?? "") ?? .gray
        language = AppLanguage(rawValue: defaults.string(forKey: "language") ?? "") ?? .system
        copyDestinationPath = defaults.string(forKey: "copyDestination")
            ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path
            ?? NSHomeDirectory() + "/Desktop"
        let stored = (defaults.stringArray(forKey: "sectionOrder") ?? []).compactMap(PanelSection.init(rawValue:))
        // Keep the saved order, and append sections added in later versions.
        var order = stored
        for section in Settings.defaultOrder where !order.contains(section) { order.append(section) }
        sectionOrder = order
        if let collapsed = defaults.stringArray(forKey: "collapsedSections") {
            collapsedSections = Set(collapsed.compactMap(PanelSection.init(rawValue:)))
        } else {
            collapsedSections = Settings.defaultCollapsed
        }
        if let o = defaults.array(forKey: "floatingPanelOffset") as? [Double], o.count == 2 {
            floatingPanelOffset = CGSize(width: o[0], height: o[1])
        } else {
            floatingPanelOffset = .zero
        }
    }

    /// The guides as chosen, whether or not they are showing.
    var guideLines: GuideLines { GuideLines(kind: guideKind, columns: guideColumns, rows: guideRows) }

    /// Picks a kind of guide and shows it: choosing one is asking to see it.
    func chooseGuide(_ kind: GuideLines.Kind) {
        guideKind = kind
        showGuides = true
    }

    /// Sets the grid's parts. Changing them means the grid is wanted, so it is selected and shown.
    func setGuideGrid(columns: Int? = nil, rows: Int? = nil) {
        if let columns { guideColumns = GuideLines.clamp(columns) }
        if let rows { guideRows = GuideLines.clamp(rows) }
        chooseGuide(.grid)
    }

    var copyDestination: URL { URL(fileURLWithPath: copyDestinationPath, isDirectory: true) }

    func resetPanelLayout() {
        sectionOrder = Settings.defaultOrder
        collapsedSections = Settings.defaultCollapsed
        floatingPanelOffset = .zero
    }

    func move(_ section: PanelSection, before target: PanelSection) {
        guard section != target, let from = sectionOrder.firstIndex(of: section) else { return }
        var order = sectionOrder
        order.remove(at: from)
        let to = order.firstIndex(of: target) ?? order.endIndex
        order.insert(section, at: to)
        sectionOrder = order
    }

    func move(_ section: PanelSection, after target: PanelSection) {
        guard section != target, let from = sectionOrder.firstIndex(of: section) else { return }
        var order = sectionOrder
        order.remove(at: from)
        let to = (order.firstIndex(of: target) ?? order.endIndex - 1) + 1
        order.insert(section, at: min(to, order.endIndex))
        sectionOrder = order
    }
}
