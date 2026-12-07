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
              window.maxY >= screen.maxY - 12,                  // and (nearly) down to the bottom edge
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
    private var observedWindows: [AXUIElement] = []
    private var activation: NSObjectProtocol?
    private var pending: Task<Void, Never>?
    private var poll: Timer?
    private var loggedUntrusted = false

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
        // Notifications miss some changes (tiling, other apps' window managers,
        // permission granted later), so also look once a second. It only reads
        // the front app's few windows.
        poll = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        tick()
    }

    /// Re-checks the front app's windows (e.g. after the Dock's height changed).
    func scheduleCheck(delay: Int = 250) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled else { return }
            self?.fitFrontWindows()
        }
    }

    private func tick() {
        guard AXIsProcessTrusted() else {
            if !loggedUntrusted {
                loggedUntrusted = true
                Log.app.notice("dock space: no Accessibility permission, windows can't be kept above the Dock")
            }
            return
        }
        loggedUntrusted = false
        guard reservedHeight() != nil, let front = NSWorkspace.shared.frontmostApplication else { return }
        observe(front.processIdentifier)
        fitFrontWindows()
    }

    private func fitFrontWindows() {
        guard AXIsProcessTrusted(), let reserved = reservedHeight(),
              let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier,
              let main = NSScreen.screens.first else { return }
        let screen = CGRect(origin: .zero, size: main.frame.size)
        let windows = WindowManager.windows(pid: app.processIdentifier)
        watch(windows)
        for window in windows {
            if (WindowManager.attribute(window, "AXFullScreen") as? Bool) == true { continue }
            guard let frame = WindowManager.frame(of: window),
                  let target = DockSpace.fitted(frame, screen: screen, reserved: reserved) else { continue }
            var size = target.size
            guard let value = AXValueCreate(.cgSize, &size) else { continue }
            let result = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
            if result == .success {
                Log.app.notice("kept a window above the Dock (\(app.localizedName ?? "?", privacy: .public)) \(Int(frame.maxY)) → \(Int(target.maxY))")
            } else {
                Log.app.notice("couldn't resize a window of \(app.localizedName ?? "?", privacy: .public): AX error \(result.rawValue)")
            }
        }
    }

    private func observe(_ pid: pid_t) {
        guard pid != observedPID, pid != ProcessInfo.processInfo.processIdentifier, AXIsProcessTrusted() else { return }
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        observedWindows = []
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
        for name in [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification,
                     kAXWindowResizedNotification, kAXWindowMovedNotification] {
            AXObserverAddNotification(created, app, name as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        observer = created
        watch(WindowManager.windows(pid: pid))
    }

    /// Many apps only post moved/resized on the window itself, not on the app.
    private func watch(_ windows: [AXUIElement]) {
        guard let observer else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for window in windows where !observedWindows.contains(where: { CFEqual($0, window) }) {
            observedWindows.append(window)
            AXObserverAddNotification(observer, window, kAXResizedNotification as CFString, refcon)
            AXObserverAddNotification(observer, window, kAXMovedNotification as CFString, refcon)
        }
        if observedWindows.count > 40 { observedWindows.removeFirst(observedWindows.count - 40) }
    }
}
