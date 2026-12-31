import AppKit
import FocusLensKit
import SwiftUI

@main
struct FocusLensApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: ViewerModel

    init() {
        let model = ViewerModel(settings: AppEnvironment.makeSettings())
        _model = State(initialValue: model)
        AppDelegate.model = model
    }

    var body: some Scene {
        let lang = model.settings.language
        Window("FocusLens", id: "viewer") {
            ViewerView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 480)
                .onAppear { AppDelegate.viewerDidAppear() }
        }
        .defaultSize(width: 1360, height: 880)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(lang.text(.openMenu)) { model.showOpenPanel() }.keyboardShortcut("o")
                Button(lang.text(.copyTo)) { model.copyCurrent() }.keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(model.current == nil)
                Button(lang.text(.moveToTrash)) { model.deleteCurrent() }.keyboardShortcut(.delete, modifiers: .command)
                    .disabled(model.current == nil)
                Button(lang.text(.showInFinder)) {
                    if let urls = model.current?.allURLs { NSWorkspace.shared.activateFileViewerSelecting(urls) }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model.current == nil)
            }
            CommandGroup(replacing: .undoRedo) {
                Button(lang.text(.undoTrash)) { model.undoDelete() }.keyboardShortcut("z", modifiers: .command)
                    .disabled(!model.canUndoDelete)
            }
            CommandMenu(lang.text(.goMenu)) {
                Button(lang.text(.previous)) { model.previous() }.keyboardShortcut(.leftArrow, modifiers: [])
                Button(lang.text(.next)) { model.next() }.keyboardShortcut(.rightArrow, modifiers: [])
                Button(lang.text(.previous) + " ↑") { model.previous() }.keyboardShortcut(.upArrow, modifiers: [])
                Button(lang.text(.next) + " ↓") { model.next() }.keyboardShortcut(.downArrow, modifiers: [])
                Button(lang.text(.next) + " ␣") { model.next() }.keyboardShortcut(.space, modifiers: [])
                Divider()
                Button("⇤") { model.first() }.keyboardShortcut(.home, modifiers: [])
                Button("⇥") { model.last() }.keyboardShortcut(.end, modifiers: [])
            }
            CommandGroup(after: .sidebar) {
                @Bindable var model = model
                @Bindable var settings = model.settings
                Toggle(lang.text(.focusPoint), isOn: $model.showFocus).keyboardShortcut("f", modifiers: [])
                Toggle(lang.text(.sharpness), isOn: $model.showSharpness).keyboardShortcut("s", modifiers: [])
                Toggle(lang.text(.softAreas), isOn: $model.showSoft).keyboardShortcut("o", modifiers: [])
                Toggle(lang.text(.highlights), isOn: $model.showHighlights).keyboardShortcut("h", modifiers: [])
                Toggle(lang.text(.shadows), isOn: $model.showShadows).keyboardShortcut("b", modifiers: [])
                Toggle(lang.text(.zoomActual), isOn: $model.isActualSize).keyboardShortcut("z", modifiers: [])
                Button(lang.text(.zoomIn)) { model.zoomStep(1) }.keyboardShortcut("=", modifiers: .command)
                Button(lang.text(.zoomOut)) { model.zoomStep(-1) }.keyboardShortcut("-", modifiers: .command)
                Button(lang.text(.zoomToFit)) { model.zoomToFit() }.keyboardShortcut("0", modifiers: .command)
                Picker(lang.text(.setPhotoChangeZoom), selection: $settings.photoChangeZoom) {
                    Text(lang.text(.setPhotoChangeFit)).tag(PhotoChangeZoom.fit)
                    Text(lang.text(.setPhotoChangeKeep)).tag(PhotoChangeZoom.keep)
                    Text(lang.text(.setPhotoChangeFocus)).tag(PhotoChangeZoom.focus)
                }
                Toggle(lang.text(.showHDR), isOn: $model.showHDR).keyboardShortcut("r", modifiers: [])
                Toggle(lang.text(.guides), isOn: $settings.showGuides).keyboardShortcut("g", modifiers: [])
                Picker(lang.text(.guideKind), selection: Binding(get: { settings.guideKind }, set: { settings.chooseGuide($0) })) {
                    Text(lang.text(.guideThirds)).tag(GuideLines.Kind.thirds)
                    Text(lang.text(.guideGrid)).tag(GuideLines.Kind.grid)
                    Text(lang.text(.guideDiagonals)).tag(GuideLines.Kind.diagonals)
                }
                Divider()
                Toggle(lang.text(.toggleInfo), isOn: $settings.showPanel).keyboardShortcut("i")
                Toggle(lang.text(.toggleFilmstrip), isOn: $settings.showFilmstrip).keyboardShortcut("t")
                Divider()
            }
        }

        SwiftUI.Settings {
            SettingsView().environment(model)
        }
    }
}

/// Process-wide wiring that must exist before the first scene is built.
enum AppEnvironment {
    /// End-to-end runs use a throw-away defaults domain so they never disturb real preferences.
    static func makeSettings() -> Settings {
        if let suite = E2ERunner.defaultsSuiteName, let defaults = UserDefaults(suiteName: suite) {
            defaults.removePersistentDomain(forName: suite)
            return Settings(defaults: defaults)
        }
        return Settings()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var model: ViewerModel?
    @MainActor private static var pendingURLs: [URL] = []
    @MainActor private static var appeared = false

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            guard let url = urls.first else { return }
            if AppDelegate.appeared { AppDelegate.model?.open(url) } else { AppDelegate.pendingURLs = [url] }
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @MainActor static func viewerDidAppear() {
        guard !appeared else { return }
        appeared = true
        if let url = pendingURLs.first { model?.open(url) }
        // `--open <path>` opens a photo at launch, as a double-click in Finder would.
        if pendingURLs.isEmpty, let i = CommandLine.arguments.firstIndex(of: "--open"), i + 1 < CommandLine.arguments.count {
            model?.open(URL(fileURLWithPath: (CommandLine.arguments[i + 1] as NSString).expandingTildeInPath))
        }
        pendingURLs = []
        if let model { E2ERunner.startIfRequested(model: model) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }
}
