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
        @Bindable var model = model
        return Form {
            Section {
                Toggle(lang.text(.setMergePairs), isOn: $settings.mergePairs)
                    .onChange(of: settings.mergePairs) { _, _ in model.regroup() }
                Picker(lang.text(.setPairDisplay), selection: $settings.pairDisplay) {
                    Text(lang.text(.setPairRAW)).tag(PairDisplay.raw)
                    Text(lang.text(.setPairRendered)).tag(PairDisplay.rendered)
                }
                .disabled(!settings.mergePairs)
                .onChange(of: settings.pairDisplay) { _, _ in model.regroup() }
            } footer: {
                Text(lang.text(.setMergePairsHelp)).font(.callout).foregroundStyle(.secondary)
            }
            Section {
                Toggle(lang.text(.showHDR), isOn: $model.showHDR)
            }
        }
        .formStyle(.grouped)
    }

    private func interface(_ lang: AppLanguage) -> some View {
        @Bindable var settings = model.settings
        return Form {
            Section(lang.text(.setPanel)) {
                Toggle(lang.text(.setShowPanel), isOn: $settings.showPanel)
                Picker(lang.text(.setPanelMode), selection: $settings.panelMode) {
                    Text(lang.text(.setDocked)).tag(PanelMode.docked)
                    Text(lang.text(.setFloating)).tag(PanelMode.floating)
                }
                Picker(lang.text(.setMap), selection: $settings.mapLook) {
                    Text(lang.text(.setMapSatellite)).tag(MapLook.satellite)
                    Text(lang.text(.setMapHybrid)).tag(MapLook.hybrid)
                    Text(lang.text(.setMapStandard)).tag(MapLook.standard)
                }
                Button(lang.text(.setResetLayout)) { settings.resetPanelLayout() }
            }
            Section {
                Toggle(lang.text(.setFilmstrip), isOn: $settings.showFilmstrip)
                Toggle(lang.text(.setToolbarLabels), isOn: $settings.toolbarLabels)
            } footer: {
                Text(lang.text(.setToolbarLabelsHelp)).font(.callout).foregroundStyle(.secondary)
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
                LabeledContent(lang.text(.setCopyDestination)) {
                    HStack {
                        Text(settings.copyDestination.path(percentEncoded: false))
                            .lineLimit(1).truncationMode(.head).foregroundStyle(.secondary)
                        Button(lang.text(.setChoose)) { model.chooseCopyDestination() }
                    }
                }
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
