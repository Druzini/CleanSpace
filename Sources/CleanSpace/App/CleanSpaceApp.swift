import SwiftUI
import Combine

struct CleanSpaceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("CleanSpace", systemImage: "sparkles.rectangle.stack") {
            MenuBarContent().injecting(appDelegate.state)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().injecting(appDelegate.state)
        }
    }
}

extension View {
    /// Injects every shared model so any view can use @EnvironmentObject.
    func injecting(_ state: AppState) -> some View {
        self.environmentObject(state)
            .environmentObject(state.settings)
            .environmentObject(state.workspaces)
            .environmentObject(state.inbox)
            .environmentObject(state.recents)
            .environmentObject(state.cleaner)
            .environmentObject(state.license)
            .environmentObject(state.takeover)
            .environmentObject(state.dock)
            .environmentObject(state.home)
            .environmentObject(state.catalog)
            .environmentObject(state.styles)
            .environmentObject(state.autoSwitch)
    }
}

/// Shared app state, owned by the AppDelegate so AppKit windows (desktop,
/// Dock, drawer, picker) and SwiftUI scenes see the same objects.
@MainActor
final class AppState: ObservableObject {
    let settings = AppSettings()
    let workspaces = WorkspaceStore()
    let inbox = InboxMonitor()
    let recents = RecentItemsProvider()
    let cleaner = DesktopCleaner()
    let license = LicenseManager()
    let takeover = SystemTakeover()
    let dock = DockModel()
    let home = HomeStore()
    let catalog = AppCatalog()
    let styles = StyleStore()
    let focusGuard = FocusGuard()
    private(set) lazy var autoSwitch = AutoSwitchController(state: self)

    init() {
        home.styleLookup = { [styles] id in styles.style(id) }
    }

    // Wired up by AppDelegate.
    var openDrawer: () -> Void = {}
    var openSettings: () -> Void = {}
    var runSetup: () -> Void = {}
    var openStylePicker: () -> Void = {}

    /// The pencil beside the Dock: Settings, straight into the current style's editor.
    func openStyleEditor() {
        SettingsRouter.shared.openStyle(styles.activeID)
        openSettings()
    }
    var openCommandBar: () -> Void = {}

    /// Off for tools like `--snapshot` that must never change the Mac's settings.
    var systemSideEnabled = true

    /// Switches the whole environment. Everything visual is drawn by CleanSpace,
    /// so this is one animated SwiftUI update plus a couple of cheap system calls.
    /// `byHand` is false for switches made by rules and links.
    func applyStyle(_ id: String, animated: Bool = true, byHand: Bool = true) {
        if byHand { autoSwitch.pickedByHand() }
        pendingSwitch += 1
        // Animated: the home screen moves first, the way the picker's preview does,
        // and the heavier part (Dock, menu bar, live widgets) lands once it has
        // settled. Doing both in one frame drops the animation's first frames,
        // worst when a menu is still closing.
        if animated, styles.shownID != id {
            let token = pendingSwitch
            DispatchQueue.main.async { [self] in
                guard token == pendingSwitch else { return }
                StyleTiming.begin(id)
                styles.preview(id)
                DispatchQueue.main.asyncAfter(deadline: .now() + styles.transition.duration + 0.05) { [self] in
                    guard token == pendingSwitch else { return }
                    commitStyle(id, animated: true)
                }
            }
            return
        }
        StyleTiming.begin(id)
        commitStyle(id, animated: animated)
    }

    /// Bumped by every switch request, so a staged switch overtaken by a newer one is dropped.
    private var pendingSwitch = 0

    private func commitStyle(_ id: String, animated: Bool) {
        var t = CACurrentMediaTime()
        func lap(_ name: String) {
            let now = CACurrentMediaTime()
            StyleTiming.part(name, (now - t) * 1000)
            t = now
        }
        styles.prepareTransition(to: id, animated: animated)
        styles.setActive(id)
        lap("setActive")
        // The home screen fades between its pages by itself; wrapping its data
        // change in an animation would make SwiftUI rebuild every widget.
        home.activate(styleID: id)
        lap("home")
        if animated {
            withAnimation(.easeInOut(duration: 0.35)) { dock.activate(styleID: id) }
        } else {
            dock.activate(styleID: id)
        }
        lap("dock")
        applySystemSide()
        lap("system")
    }

    /// The parts of a style that live outside CleanSpace's own windows.
    func applySystemSide() {
        guard systemSideEnabled else { return }
        let style = styles.active
        // Nothing is blocked while macOS has its own desktop back.
        let inCharge = takeover.isEnabled || settings.desktopLayerEnabled
        focusGuard.update(blocked: inCharge ? style.blockedApps : [], mode: style.blockMode)
        takeover.setMenuBarHidden(style.hideMenuBar)
        takeover.showWallpaper(style.customWallpaperPath)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    private var desktop: DesktopLayerController?
    private var dock: DockController?
    private var drawer: AppDrawerController?
    private var picker: StylePickerController?
    private var commandBar: CommandBarController?
    private let dockSpace = DockSpaceKeeper()
    private var appMenu: AppMenuStripController?
    private let setup = SetupWindowController()
    private let settingsWindow = SettingsWindowController()
    private var styleEdits: AnyCancellable?
    private var wallpaperEdits: AnyCancellable?
    private var analysisObserver: NSObjectProtocol?
    private var libraryEdits: AnyCancellable?
    private var launched = false
    private var spaceObservers: [NSObjectProtocol] = []
    private var waitingLinks: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.app.notice("launch: accessibility \(AXIsProcessTrusted() ? "trusted" : "missing", privacy: .public)")
        state.inbox.start(folders: state.settings.inboxFolders)
        state.recents.start()
        state.catalog.reload()

        let desktop = DesktopLayerController(state: state)
        self.desktop = desktop
        // First run: the setup comes first; widgets behind it would ask for permissions out of nowhere.
        if state.settings.desktopLayerEnabled, state.settings.setupCompleted { desktop.show() }
        state.settings.onDesktopLayerToggle = { [weak desktop] enabled in
            enabled ? desktop?.show() : desktop?.hide()
        }

        let dock = DockController(state: state)
        self.dock = dock
        dockSpace.reservedHeight = { [weak dock] in dock?.reservedHeight }
        let appMenu = AppMenuStripController(state: state, dock: dock)
        self.appMenu = appMenu
        dock.onLayoutChange = { [weak self] in
            self?.dockSpace.scheduleCheck()
            self?.appMenu?.layout()
        }
        let drawer = AppDrawerController(state: state)
        drawer.anchorY = { [weak dock] in dock?.barTop ?? 120 }
        drawer.onVisibilityChange = { [weak dock] open in dock?.setPinnedOpen(open) }
        self.drawer = drawer
        let picker = StylePickerController(state: state)
        picker.anchorY = { [weak dock] in dock?.barTop ?? 120 }
        picker.onVisibilityChange = { [weak dock] open in dock?.setPinnedOpen(open) }
        self.picker = picker

        let commandBar = CommandBarController(state: state)
        self.commandBar = commandBar
        state.openCommandBar = { [weak commandBar] in commandBar?.toggle() }
        GlobalHotKey.shared.action = { [weak commandBar] in commandBar?.toggle() }
        GlobalHotKey.shared.register(HotKeyChoice.current)

        state.openDrawer = { [weak self] in self?.drawer?.toggle() }
        state.openStylePicker = { [weak self] in self?.picker?.toggle() }
        state.openSettings = { [weak self] in
            guard let self else { return }
            self.settingsWindow.show(state: self.state)
        }
        state.runSetup = { [weak self] in self?.showSetup() }
        if CommandLine.arguments.contains("--benchmark-styles") { StyleBenchmark.run(state) }
        // Photos imported before the analysis existed (or by an older version) get analysed once.
        Task { @MainActor in
            await PhotoLibrary.shared.addStarterPhotos()
            try? await Task.sleep(for: .seconds(6))
            await PhotoLibrary.shared.analyzeMissing()
        }
        // `--import-wallpapers=<folder>` adds a folder of photos to the wallpaper library.
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--import-wallpapers=") }) {
            let folder = URL(fileURLWithPath: (String(arg.dropFirst("--import-wallpapers=".count)) as NSString).expandingTildeInPath)
            Task { @MainActor in
                let r = await PhotoLibrary.shared.importFolder(folder)
                NSLog("CleanSpace: imported wallpapers: \(r.added) added, \(r.duplicates) duplicates, \(r.failed) failed")
            }
        }
        // `--open-setup` opens the setup at launch (for development and screenshots).
        if CommandLine.arguments.contains("--open-setup"), state.settings.setupCompleted {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.state.runSetup() }
        }
        // `--open-apps` opens All Apps at launch (for development and screenshots).
        if CommandLine.arguments.contains("--open-apps") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.state.openDrawer() }
        }
        // `--open-settings[=pane]` opens Settings at launch (for development and screenshots).
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--open-settings") }) {
            let name = arg.split(separator: "=").dropFirst().first.map(String.init) ?? ""
            SettingsRouter.shared.pane = SettingsPane(rawValue: name) ?? .general
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.state.openSettings() }
        }
        state.takeover.onChange = { [weak self] in
            self?.syncDock()
            self?.state.applySystemSide()
        }

        // Editing the active style in Settings applies live.
        styleEdits = state.styles.$styles.dropFirst().debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.state.applySystemSide() }

        // A new photo for a style: lay its widgets out around the photo.
        var photoChanges = PhotoChanges(state.styles.styles)
        wallpaperEdits = state.styles.$styles.dropFirst().receive(on: RunLoop.main).sink { [weak self] styles in
            for id in photoChanges.changed(in: styles) { self?.state.home.compose(styleID: id) }
        }
        // Every style has a photo: also after the first import, or when one is removed.
        state.styles.fillPhotos(from: .shared)
        libraryEdits = PhotoLibrary.shared.$photos.dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.state.styles.fillPhotos(from: .shared) }
        analysisObserver = NotificationCenter.default.addObserver(forName: PhotoAnalysisIndex.didChange, object: nil,
                                                                  queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.state.home.analysisArrived() }
        }
        // Analyses already on disk: compose what was waiting since before this build.
        state.home.analysisArrived()

        state.applyStyle(state.styles.activeID, animated: false, byHand: false)

        if state.settings.setupCompleted {
            if state.takeover.isEnabled { state.takeover.apply() }
            state.applySystemSide()
            syncDock()
            state.autoSwitch.start()
        } else {
            showSetup()
        }
        launched = true
        // The Mac keeps a wallpaper per Space and per display: each gets the photo when it's first seen.
        let follow: (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                guard let state = self?.state, state.settings.setupCompleted else { return }
                state.takeover.showWallpaper(state.styles.active.customWallpaperPath)
            }
        }
        spaceObservers = [
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                              object: nil, queue: .main, using: follow),
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                   object: nil, queue: .main, using: follow),
        ]
        waitingLinks.forEach(open)
        waitingLinks = []
    }

    private func open(_ url: URL) {
        url.isFileURL ? state.openStyleFile(url) : state.autoSwitch.open(url)
    }

    /// `cleanspace://style/…`, opened by Shortcuts when a Focus turns on or off, and style files.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard state.settings.setupCompleted else { return }
        // A link that launched the app arrives before the desktop is up.
        if launched { urls.forEach(open) } else { waitingLinks += urls }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Never leave the Mac without a Dock: hand control back to macOS.
        if state.takeover.isEnabled { state.takeover.revertSystem() }
        state.focusGuard.update(blocked: [], mode: .hide)
        state.home.saveNow()
        state.inbox.stop()
        state.recents.stop()
    }

    private func syncDock() {
        if state.takeover.showsCustomDock {
            dock?.show()
            keepWindowsAboveDock()
        } else {
            dock?.hide()
        }
    }

    /// Windows stretched to full height would hide under the Dock; trimming them
    /// needs Accessibility, which macOS asks for once.
    private func keepWindowsAboveDock() {
        let asked = "dockSpace.askedForAccess"
        if !AXIsProcessTrusted() && !AppEnvironment.defaults.bool(forKey: asked) {
            AppEnvironment.defaults.set(true, forKey: asked)
            WindowManager.requestAccess()
        }
        dockSpace.start()
    }

    private func showSetup() {
        setup.show(state: state) { [weak self] in
            self?.state.settings.desktopLayerEnabled = true
            self?.syncDock()
            self?.state.autoSwitch.start()
        }
    }
}
