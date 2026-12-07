import SwiftUI

@main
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
    }
}

/// Shared app state, owned by the AppDelegate so both the desktop layer
/// (AppKit windows) and SwiftUI scenes see the same objects.
@MainActor
final class AppState: ObservableObject {
    let settings = AppSettings()
    let workspaces = WorkspaceStore()
    let inbox = InboxMonitor()
    let recents = RecentItemsProvider()
    let cleaner = DesktopCleaner()
    let license = LicenseManager()
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    private var desktop: DesktopLayerController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        state.inbox.start(folders: state.settings.inboxFolders)
        state.recents.start()

        let desktop = DesktopLayerController(state: state)
        self.desktop = desktop
        if state.settings.desktopLayerEnabled { desktop.show() }

        state.settings.onDesktopLayerToggle = { [weak desktop] enabled in
            enabled ? desktop?.show() : desktop?.hide()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        state.inbox.stop()
        state.recents.stop()
    }
}
