import SwiftUI

struct SettingsView: View {
    @Environment(ViewerModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        let lang = settings.language
        Form {
            Section(lang.text(.setPanel)) {
                Picker(lang.text(.setPanelMode), selection: $settings.panelMode) {
                    Text(lang.text(.setDocked)).tag(PanelMode.docked)
                    Text(lang.text(.setFloating)).tag(PanelMode.floating)
                }
                .pickerStyle(.radioGroup)
                Toggle(lang.text(.setShowPanel), isOn: $settings.showPanel)
                Toggle(lang.text(.setFilmstrip), isOn: $settings.showFilmstrip)
                Button(lang.text(.setResetLayout)) { settings.resetPanelLayout() }
            }
            Section(lang.text(.setGeneral)) {
                Toggle(lang.text(.setMergePairs), isOn: $settings.mergePairs)
                    .onChange(of: settings.mergePairs) { _, _ in model.regroup() }
                Text(lang.text(.setMergePairsHelp)).font(.callout).foregroundStyle(.secondary)
                Picker(lang.text(.setPairDisplay), selection: $settings.pairDisplay) {
                    Text(lang.text(.setPairRAW)).tag(PairDisplay.raw)
                    Text(lang.text(.setPairRendered)).tag(PairDisplay.rendered)
                }
                .disabled(!settings.mergePairs)
                .onChange(of: settings.pairDisplay) { _, _ in model.regroup() }
                LabeledContent(lang.text(.setCopyDestination)) {
                    HStack {
                        Text(settings.copyDestination.path(percentEncoded: false))
                            .lineLimit(1).truncationMode(.head).foregroundStyle(.secondary)
                        Button(lang.text(.setChoose)) { model.chooseCopyDestination() }
                    }
                }
                Picker(lang.text(.setMap), selection: $settings.mapLook) {
                    Text(lang.text(.setMapSatellite)).tag(MapLook.satellite)
                    Text(lang.text(.setMapHybrid)).tag(MapLook.hybrid)
                    Text(lang.text(.setMapStandard)).tag(MapLook.standard)
                }
                Picker(lang.text(.setScroll), selection: $settings.scrollMode) {
                    Text(lang.text(.setScrollZoom)).tag(ScrollMode.zoom)
                    Text(lang.text(.setScrollNavigate)).tag(ScrollMode.navigate)
                    Text(lang.text(.setScrollNone)).tag(ScrollMode.none)
                }
                Text(lang.text(.setScrollHelp)).font(.callout).foregroundStyle(.secondary)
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
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .preferredColorScheme(.dark)
    }
}
