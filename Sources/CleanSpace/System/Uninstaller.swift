import AppKit

/// Takes CleanSpace off the Mac: macOS gets its own settings back first, then the
/// data and the app go to the Trash (so a change of mind costs nothing).
enum Uninstaller {
    /// Moves what exists to the Trash; returns what couldn't be moved.
    static func trash(_ urls: [URL], using move: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) -> [URL] {
        urls.filter { url in
            guard FileManager.default.fileExists(atPath: url.path) else { return false }
            do { try move(url); return false } catch { return true }
        }
    }

    @MainActor
    static func confirmAndRun(_ state: AppState) {
        let alert = NSAlert()
        alert.messageText = "Uninstall CleanSpace?"
        alert.informativeText = "Your Mac goes back to its own Dock, desktop and wallpaper. CleanSpace, its styles, widgets, notes and wallpapers move to the Trash, and your Google sign-in is removed. Your own files aren't touched."
        alert.addButton(withTitle: "Uninstall").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        state.restoreMac()
        Keychain.deleteAll()
        let bundleID = Bundle.main.bundleIdentifier ?? "app.cleanspace.CleanSpace"
        let app = Bundle.main.bundleURL
        let left = trash([AppEnvironment.userSupportDirectory] + (app.pathExtension == "app" ? [app] : []))
        UserDefaults.standard.removePersistentDomain(forName: bundleID)
        UserDefaults.standard.synchronize()
        // macOS keeps permissions for apps that are gone; forget them too.
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "All", bundleID]
        try? reset.run()
        reset.waitUntilExit()
        if !left.isEmpty {
            let note = NSAlert()
            note.messageText = "Almost done"
            note.informativeText = "These couldn't be moved to the Trash; you can delete them yourself:\n" + left.map(\.path).joined(separator: "\n")
            note.runModal()
        }
        // Not terminate(): saving on the way out would create the data folder again.
        exit(0)
    }
}
