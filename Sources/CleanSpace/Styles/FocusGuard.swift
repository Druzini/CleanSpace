import AppKit

/// Keeps a style's blocked apps out of the way: hides (or quits) them when the
/// style turns on, whenever they launch or get activated, and un-hides what it
/// hid when you switch to a style that allows them again.
@MainActor
final class FocusGuard {
    private(set) var blocked: Set<String> = []
    private var mode: BlockMode = .hide
    private var hiddenByUs: Set<pid_t> = []
    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated {
                    guard let self, let app else { return }
                    // Give a launching app a moment to finish opening, or hide() is ignored.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.enforce(app) }
                }
            })
        }
    }

    func update(blocked list: [String], mode: BlockMode) {
        let newBlocked = Set(list)
        for app in NSWorkspace.shared.runningApplications where hiddenByUs.contains(app.processIdentifier) {
            if !newBlocked.contains(app.bundleIdentifier ?? "") {
                app.unhide()
                hiddenByUs.remove(app.processIdentifier)
            }
        }
        blocked = newBlocked
        self.mode = mode
        NSWorkspace.shared.runningApplications.forEach(enforce)
    }

    func isBlocked(bundleID: String?) -> Bool {
        bundleID.map(blocked.contains) ?? false
    }

    private func enforce(_ app: NSRunningApplication) {
        guard let id = app.bundleIdentifier, blocked.contains(id), !app.isTerminated else { return }
        switch mode {
        case .hide:
            app.hide()
            hiddenByUs.insert(app.processIdentifier)
        case .quit:
            app.terminate()
        }
    }
}
