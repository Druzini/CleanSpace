import AppKit
import SwiftUI

/// Places one borderless, full-screen window per display at desktop level:
/// above the wallpaper, below every app window. This is what makes
/// CleanSpace "be" the desktop.
@MainActor
final class DesktopLayerController {
    private let state: AppState
    private var windows: [CGDirectDisplayID: NSWindow] = [:]
    private var screenObserver: NSObjectProtocol?

    init(state: AppState) {
        self.state = state
    }

    func show() {
        rebuildWindows()
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.rebuildWindows() }
            }
        }
    }

    func hide() {
        windows.values.forEach { $0.orderOut(nil) }
        windows.removeAll()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
    }

    private func rebuildWindows() {
        let screens = NSScreen.screens
        let liveIDs = Set(screens.compactMap(\.displayID))

        // Drop windows for displays that went away.
        for (id, window) in windows where !liveIDs.contains(id) {
            window.orderOut(nil)
            windows[id] = nil
        }

        for screen in screens {
            guard let id = screen.displayID else { continue }
            let window = windows[id] ?? makeWindow(isMain: screen == NSScreen.screens.first)
            window.setFrame(screen.frame, display: true)
            window.orderFront(nil)
            windows[id] = window
        }
    }

    private func makeWindow(isMain: Bool) -> NSWindow {
        let window = DesktopWindow(
            contentRect: .zero,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        // Just above Finder's icon layer, so we can cover/replace it.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: HomeScreenView(isPrimaryDisplay: isMain).injecting(state)
        )
        return window
    }
}

/// Borderless windows refuse key status by default; we need it for clicks & search.
private final class DesktopWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
