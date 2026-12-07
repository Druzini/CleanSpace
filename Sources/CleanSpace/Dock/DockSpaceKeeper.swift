import AppKit
import ApplicationServices

/// macOS doesn't know about CleanSpace's Dock, so a maximized or zoomed window
/// stretches to the bottom of the screen and hides under it. This keeps such
/// windows above the Dock, the way the real Dock reserves its space.
///
/// Only windows that reach the bottom edge (zoomed, maximized, snapped) are
/// trimmed; a window the user placed partly behind the Dock is left alone.
/// Needs Accessibility permission (the same one window layouts use).
enum DockSpace {
    /// The frame a window should have, or nil if it's fine.
    /// All rects are in Accessibility coordinates (origin top-left of the main display).
    static func fitted(_ window: CGRect, screen: CGRect, reserved: CGFloat) -> CGRect? {
        guard reserved > 0 else { return nil }
        let dockTop = screen.maxY - reserved
        guard window.maxY > dockTop + 1,                        // reaches into the Dock
              window.maxY >= screen.maxY - 6,                   // and down to the bottom edge
              window.minX < screen.maxX, window.maxX > screen.minX,
              window.minY >= screen.minY - 1,                   // on this display
              dockTop - window.minY >= 200 else { return nil }  // still a usable window after trimming
        return CGRect(x: window.minX, y: window.minY, width: window.width, height: dockTop - window.minY)
    }
}

@MainActor
final class DockSpaceKeeper {
    /// Height to keep clear at the bottom of the main display; nil when the Dock is hidden.
    var reservedHeight: () -> CGFloat? = { nil }

    private var observer: AXObserver?
    private var observedPID: pid_t = 0
    private var activation: NSObjectProtocol?
    private var pending: Task<Void, Never>?

    func start() {
        guard activation == nil else { return }
        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, let pid else { return }
                self.observe(pid)
                self.scheduleCheck()
            }
        }
        if let front = NSWorkspace.shared.frontmostApplication { observe(front.processIdentifier) }
        scheduleCheck()
    }

    /// Re-checks the front app's windows (e.g. after the Dock's height changed).
    func scheduleCheck() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.fitFrontWindows()
        }
    }

    private func fitFrontWindows() {
        guard AXIsProcessTrusted(), let reserved = reservedHeight(),
              let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier,
              let main = NSScreen.screens.first else { return }
        let screen = CGRect(origin: .zero, size: main.frame.size)
        for window in WindowManager.windows(pid: app.processIdentifier) {
            if (WindowManager.attribute(window, "AXFullScreen") as? Bool) == true { continue }
            guard let frame = WindowManager.frame(of: window),
                  let target = DockSpace.fitted(frame, screen: screen, reserved: reserved) else { continue }
            var size = target.size
            if let value = AXValueCreate(.cgSize, &size) {
                AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
                Log.app.info("kept a window above the Dock (\(app.localizedName ?? "?", privacy: .public))")
            }
        }
    }

    private func observe(_ pid: pid_t) {
        guard pid != observedPID, AXIsProcessTrusted() else { return }
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        observedPID = pid
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let keeper = Unmanaged<DockSpaceKeeper>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { keeper.scheduleCheck() }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return }
        let app = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXWindowResizedNotification, kAXWindowMovedNotification,
                     kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification] {
            AXObserverAddNotification(created, app, name as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        observer = created
    }
}
