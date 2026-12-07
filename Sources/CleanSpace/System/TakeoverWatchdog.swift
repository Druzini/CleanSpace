import AppKit

/// A tiny helper process that puts macOS back if CleanSpace dies while it owns the screen.
///
/// While takeover is on, CleanSpace starts a copy of its own binary with
/// `--watchdog <pid>`. The copy waits for that pid to exit. A clean quit
/// restores the system and deletes the takeover backup first; if the backup
/// is still there when the app is gone, it crashed (or was force-quit), so the
/// watchdog restores the Dock, Finder icons, widgets and menu bar itself.
/// Nothing is installed: the helper lives and dies with the session.
@MainActor
enum TakeoverWatchdog {
    private static var helper: Process?

    /// Starts the helper for this process, once. Called whenever takeover is applied.
    static func start() {
        guard helper?.isRunning != true, let exe = Bundle.main.executableURL else { return }
        let p = Process()
        p.executableURL = exe
        p.arguments = ["--watchdog", String(ProcessInfo.processInfo.processIdentifier)]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            helper = p
            Log.watchdog.info("watchdog started, pid \(p.processIdentifier)")
        } catch {
            Log.watchdog.error("watchdog failed to start: \(error.localizedDescription, privacy: .public)")
        }
    }

    static var isRunning: Bool { helper?.isRunning == true }

    /// Runs in the helper process. Returns the exit code.
    static func watch(parent pid: pid_t) -> Int32 {
        Log.watchdog.info("watching \(pid)")
        if kill(pid, 0) != 0 {
            restoreIfNeeded()
            return 0
        }
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated {
                // Give a quitting app a moment to finish writing its own restore.
                RunLoop.main.run(until: Date().addingTimeInterval(0.5))
                restoreIfNeeded()
                exit(0)
            }
        }
        source.resume()
        // A watchdog whose parent is gone for good shouldn't outlive the session.
        RunLoop.main.run()
        return 0
    }

    private static func restoreIfNeeded() {
        let takeover = SystemTakeover()
        guard takeover.hasPendingBackup else {
            Log.watchdog.info("clean exit, nothing to restore")
            return
        }
        Log.watchdog.error("CleanSpace exited without restoring; restoring macOS settings")
        takeover.revertSystem()
    }
}
