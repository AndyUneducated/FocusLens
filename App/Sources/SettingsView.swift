import FocusLensKit
import SwiftUI

/// Settings, one page per kind of decision so no page is long.
struct SettingsView: View {
    @Environment(ViewerModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        let lang = settings.language
        TabView(selection: $settings.settingsTab) {
            photos(lang).tabItem { Label(lang.text(.setTabPhotos), systemImage: "photo") }.tag(SettingsTab.photos)
            interface(lang).tabItem { Label(lang.text(.setTabInterface), systemImage: "sidebar.right") }.tag(SettingsTab.interface)
            controls(lang).tabItem { Label(lang.text(.setTabControls), systemImage: "computermouse") }.tag(SettingsTab.controls)
            general(lang).tabItem { Label(lang.text(.setGeneral), systemImage: "gearshape") }.tag(SettingsTab.general)
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .preferredColorScheme(.dark)
    }

    private func photos(_ lang: AppLanguage) -> some View {
        @Bindable var settings = model.settings
        return Form {
            Section {
                Toggle(lang.text(.setMergePairs), isOn: $settings.mergePairs)
                Picker(lang.text(.setPairDisplay), selection: $settings.pairDisplay) {
                    Text(lang.text(.setPairRAW)).tag(PairDisplay.raw)
                    Text(lang.text(.setPairRendered)).tag(PairDisplay.rendered)
                }
                .disabled(!settings.mergePairs)
            } footer: {
                Text(lang.text(.setMergePairsHelp)).font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func interface(_ lang: AppLanguage) -> some View {
        @Bindable var settings = model.settings
        let panel: PanelChoice = !settings.showPanel ? .hidden : (settings.panelMode == .floating ? .floating : .docked)
        return Form {
            Section(lang.text(.setPanel)) {
                HStack(spacing: 14) {
                    ForEach(PanelChoice.allCases) { choice in
                        LayoutCard(title: lang.text(choice.title), selected: panel == choice,
                                   panel: choice, filmstrip: settings.showFilmstrip) {
                            settings.showPanel = choice != .hidden
                            if choice == .floating { settings.panelMode = .floating }
                            if choice == .docked { settings.panelMode = .docked }
                        }
                        .accessibilityIdentifier("panel-\(choice.rawValue)")
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
                Picker(lang.text(.setMap), selection: $settings.mapLook) {
                    Text(lang.text(.setMapSatellite)).tag(MapLook.satellite)
                    Text(lang.text(.setMapHybrid)).tag(MapLook.hybrid)
                    Text(lang.text(.setMapStandard)).tag(MapLook.standard)
                }
                Button(lang.text(.setResetLayout)) { settings.resetPanelLayout() }
            }
            Section {
                Picker(lang.text(.setBackground), selection: $settings.photoBackground) {
                    Text(lang.text(.setBackgroundGray)).tag(PhotoBackground.gray)
                    Text(lang.text(.setBackgroundBlack)).tag(PhotoBackground.black)
                }
            }
            Section {
                HStack(spacing: 14) {
                    ForEach(GuideLines.Kind.allCases) { kind in
                        GuideCard(title: lang.text(kind.title), selected: settings.guideKind == kind,
                                  lines: GuideLines(kind: kind, columns: settings.guideColumns, rows: settings.guideRows)) {
                            settings.chooseGuide(kind)
                        }
                        .accessibilityIdentifier("guide-\(kind.rawValue)")
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
                LabeledContent(lang.text(.guideGrid)) {
                    HStack(spacing: 16) {
                        CountStepper(title: lang.text(.guideColumns), value: settings.guideColumns, id: "guideColumns") {
                            settings.setGuideGrid(columns: $0)
                        }
                        CountStepper(title: lang.text(.guideRows), value: settings.guideRows, id: "guideRows") {
                            settings.setGuideGrid(rows: $0)
                        }
                    }
                }
            } header: {
                Text(lang.text(.guides))
            } footer: {
                Text(lang.text(.setGuidesHelp)).font(.callout).foregroundStyle(.secondary)
            }
            Section(lang.text(.setFilmstripTitle)) {
                HStack(spacing: 14) {
                    LayoutCard(title: lang.text(.setHidden), selected: !settings.showFilmstrip, panel: panel, filmstrip: false) {
                        settings.showFilmstrip = false
                    }
                    LayoutCard(title: lang.text(.setShown), selected: settings.showFilmstrip, panel: panel, filmstrip: true) {
                        settings.showFilmstrip = true
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
            }
        }
        .formStyle(.grouped)
    }

    private func controls(_ lang: AppLanguage) -> some View {
        @Bindable var settings = model.settings
        return Form {
            Section {
                Picker(lang.text(.setScroll), selection: $settings.scrollMode) {
                    Text(lang.text(.setScrollZoom)).tag(ScrollMode.zoom)
                    Text(lang.text(.setScrollNavigate)).tag(ScrollMode.navigate)
                    Text(lang.text(.setScrollNone)).tag(ScrollMode.none)
                }
            } footer: {
                Text(lang.text(.setScrollHelp)).font(.callout).foregroundStyle(.secondary)
            }
            Section {
                Picker(lang.text(.setPhotoChangeZoom), selection: $settings.photoChangeZoom) {
                    Text(lang.text(.setPhotoChangeFit)).tag(PhotoChangeZoom.fit)
                    Text(lang.text(.setPhotoChangeKeep)).tag(PhotoChangeZoom.keep)
                    Text(lang.text(.setPhotoChangeFocus)).tag(PhotoChangeZoom.focus)
                }
            } footer: {
                Text(lang.text(.setPhotoChangeHelp)).font(.callout).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent(lang.text(.setCopyDestination)) {
                    HStack {
                        Text(settings.copyDestination.path(percentEncoded: false))
                            .lineLimit(1).truncationMode(.head).foregroundStyle(.secondary)
                        Button(lang.text(.setChoose)) { model.chooseCopyDestination() }
                    }
                }
                Picker(lang.text(.setCopyFiles), selection: $settings.copyFiles) {
                    Text(lang.text(.setCopyBoth)).tag(PairFiles.both)
                    Text(lang.text(.setCopyRendered)).tag(PairFiles.rendered)
                    Text(lang.text(.setCopyRAW)).tag(PairFiles.raw)
                }
            } footer: {
                Text(lang.text(.setCopyFilesHelp)).font(.callout).foregroundStyle(.secondary)
            }
            Section {
                Toggle(lang.text(.setConfirmDelete), isOn: $settings.confirmDelete)
            }
        }
        .formStyle(.grouped)
    }

    private func general(_ lang: AppLanguage) -> some View {
        @Bindable var settings = model.settings
        return Form {
            Section {
                Picker(lang.text(.setLanguage), selection: $settings.language) {
                    Text(lang.text(.setLangSystem)).tag(AppLanguage.system)
                    Text(lang.text(.setLangEnglish)).tag(AppLanguage.english)
                    Text(lang.text(.setLangChinese)).tag(AppLanguage.chinese)
                }
            }
            Section {
                Label(lang.text(.setReadOnlyNote), systemImage: "lock.shield").font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

extension GuideLines.Kind {
    var title: L {
        switch self {
        case .thirds: return .guideThirds
        case .grid: return .guideGrid
        case .diagonals: return .guideDiagonals
        }
    }
}

/// One kind of guide, drawn over a small photo, with its name below.
private struct GuideCard: View {
    let title: String
    let selected: Bool
    let lines: GuideLines
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                LinearGradient(colors: [Color(red: 0.20, green: 0.26, blue: 0.48), Color(red: 0.80, green: 0.52, blue: 0.36)],
                               startPoint: .top, endPoint: .bottom)
                    .overlay {
                        GeometryReader { geo in
                            Path { p in
                                for s in lines.segments {
                                    p.move(to: CGPoint(x: s.from.x * geo.size.width, y: s.from.y * geo.size.height))
                                    p.addLine(to: CGPoint(x: s.to.x * geo.size.width, y: s.to.y * geo.size.height))
                                }
                            }
                            .stroke(Color.white.opacity(0.9), lineWidth: 1)
                        }
                    }
                    .frame(width: 124, height: 78)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(selected ? Color.accentColor : Color.white.opacity(0.18), lineWidth: selected ? 2.5 : 1))
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A number with a minus and a plus button: quicker to nudge than a text field, and it cannot
/// hold a value out of range.
private struct CountStepper: View {
    let title: String
    let value: Int
    let id: String
    let change: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(title).foregroundStyle(.secondary)
            Button { change(value - 1) } label: { Image(systemName: "minus").frame(width: 12, height: 12) }
                .disabled(value <= GuideLines.divisions.lowerBound)
                .accessibilityIdentifier("\(id)-minus")
            Text("\(value)").font(.body.monospacedDigit().weight(.medium)).frame(width: 24)
                .accessibilityIdentifier(id)
            Button { change(value + 1) } label: { Image(systemName: "plus").frame(width: 12, height: 12) }
                .disabled(value >= GuideLines.divisions.upperBound)
                .accessibilityIdentifier("\(id)-plus")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}

/// Where the info panel sits: the three choices the Interface page draws as pictures.
enum PanelChoice: String, CaseIterable, Identifiable {
    case hidden, floating, docked
    var id: String { rawValue }
    var title: L {
        switch self {
        case .hidden: return .setHidden
        case .floating: return .setCardFloating
        case .docked: return .setCardDocked
        }
    }
}

/// A small drawing of the window that stands for one layout choice, with its name below.
private struct LayoutCard: View {
    let title: String
    let selected: Bool
    let panel: PanelChoice
    let filmstrip: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                WindowSketch(panel: panel, filmstrip: filmstrip)
                    .frame(width: 124, height: 78)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(selected ? Color.accentColor : Color.white.opacity(0.18), lineWidth: selected ? 2.5 : 1))
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The window in miniature: toolbar, photo, and the panel and filmstrip where they would be.
private struct WindowSketch: View {
    let panel: PanelChoice
    let filmstrip: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let bar = h * 0.14, strip = filmstrip ? h * 0.17 : 0
            let side = panel == .docked ? w * 0.27 : 0
            ZStack(alignment: .topLeading) {
                Color(white: 0.10)
                // The photo: a dusk sky over a dark ridge.
                LinearGradient(colors: [Color(red: 0.20, green: 0.26, blue: 0.48), Color(red: 0.80, green: 0.52, blue: 0.36)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(width: w - side, height: h - bar - strip)
                    .overlay(alignment: .bottom) {
                        Path { p in
                            let pw = w - side, ph = (h - bar - strip) * 0.42
                            p.move(to: CGPoint(x: 0, y: ph))
                            p.addLine(to: CGPoint(x: 0, y: ph * 0.55))
                            p.addLine(to: CGPoint(x: pw * 0.22, y: ph * 0.20))
                            p.addLine(to: CGPoint(x: pw * 0.42, y: ph * 0.60))
                            p.addLine(to: CGPoint(x: pw * 0.66, y: ph * 0.10))
                            p.addLine(to: CGPoint(x: pw, y: ph * 0.50))
                            p.addLine(to: CGPoint(x: pw, y: ph))
                            p.closeSubpath()
                        }
                        .fill(Color(red: 0.09, green: 0.11, blue: 0.20))
                        .frame(height: (h - bar - strip) * 0.42)
                    }
                    .offset(y: bar)
                // Toolbar
                Color(white: 0.16).frame(height: bar)
                HStack(spacing: 2.5) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(Color(white: 0.42)).frame(width: 3.5, height: 3.5) }
                }
                .offset(x: 5, y: (bar - 3.5) / 2)
                // Info panel
                if panel == .docked {
                    PanelSketch().frame(width: side, height: h - bar - strip).offset(x: w - side, y: bar)
                } else if panel == .floating {
                    PanelSketch()
                        .frame(width: w * 0.25, height: (h - bar - strip) * 0.66)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                        .offset(x: w * 0.70, y: bar + 5)
                }
                // Filmstrip
                if filmstrip {
                    HStack(spacing: 2.5) {
                        ForEach(0..<6, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Color(white: i == 1 ? 0.62 : 0.34))
                                .frame(width: 13, height: strip - 5)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 4)
                    .frame(width: w, height: strip)
                    .background(Color(white: 0.14))
                    .offset(y: h - strip)
                }
            }
        }
    }
}

/// The info panel in miniature: a heading line and a few rows.
private struct PanelSketch: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            RoundedRectangle(cornerRadius: 1).fill(Color(white: 0.78)).frame(height: 3.5).padding(.trailing, 6)
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1).fill(Color(white: 0.46)).frame(height: 2).padding(.trailing, i % 2 == 0 ? 2 : 9)
            }
            Spacer(minLength: 0)
        }
        .padding(4)
        .background(Color(white: 0.20))
    }
}
