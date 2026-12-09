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

    init() {
        home.styleLookup = { [styles] id in styles.style(id) }
    }

    // Wired up by AppDelegate.
    var openDrawer: () -> Void = {}
    var openSettings: () -> Void = {}
    var runSetup: () -> Void = {}
    var openStylePicker: () -> Void = {}
    var openCommandBar: () -> Void = {}

    /// Off for tools like `--snapshot` that must never change the Mac's settings.
    var systemSideEnabled = true

    /// Switches the whole environment. Everything visual is drawn by CleanSpace,
    /// so this is one animated SwiftUI update plus a couple of cheap system calls.
    func applyStyle(_ id: String, animated: Bool = true) {
        let started = Date()
        styles.setActive(id)
        let change = {
            self.home.activate(styleID: id)
            self.dock.activate(styleID: id)
        }
        if animated {
            withAnimation(.easeInOut(duration: 0.35), change)
        } else {
            change()
        }
        applySystemSide()
        Log.style.info("style \(id, privacy: .public) applied in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
    }

    /// The parts of a style that live outside CleanSpace's own windows.
    func applySystemSide() {
        guard systemSideEnabled else { return }
        let style = styles.active
        focusGuard.update(blocked: style.blockedApps, mode: style.blockMode)
        takeover.setMenuBarHidden(style.hideMenuBar)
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

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.app.notice("launch: accessibility \(AXIsProcessTrusted() ? "trusted" : "missing", privacy: .public)")
        state.inbox.start(folders: state.settings.inboxFolders)
        state.recents.start()
        state.catalog.reload()

        let desktop = DesktopLayerController(state: state)
        self.desktop = desktop
        if state.settings.desktopLayerEnabled { desktop.show() }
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
        drawer = AppDrawerController(state: state)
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

        state.applyStyle(state.styles.activeID, animated: false)

        if state.settings.setupCompleted {
            if state.takeover.isEnabled { state.takeover.apply() }
            state.applySystemSide()
            syncDock()
        } else {
            showSetup()
        }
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
        }
    }
}
