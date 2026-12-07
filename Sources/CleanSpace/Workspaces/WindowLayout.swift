import AppKit
import ApplicationServices

/// One saved window: which app, its title (for matching), and its frame in
/// Accessibility coordinates (global, origin at top-left of the primary display).
struct WindowSnapshot: Codable, Hashable {
    var bundleID: String
    var title: String?
    var frame: CGRect
}

// MARK: - Pure logic (unit-tested)

enum WindowMatcher {
    /// Pairs saved snapshots with live windows of the same app.
    /// Exact title matches win; leftovers pair up in window order (front to back).
    /// Returns (snapshotIndex, windowIndex) pairs.
    static func assign(snapshots: [WindowSnapshot], liveTitles: [String?]) -> [(Int, Int)] {
        var pairs: [(Int, Int)] = []
        var freeSnaps = Array(snapshots.indices)
        var freeWins = Array(liveTitles.indices)

        for s in freeSnaps {
            guard let title = snapshots[s].title, !title.isEmpty,
                  let w = freeWins.first(where: { liveTitles[$0] == title }) else { continue }
            pairs.append((s, w))
            freeWins.removeAll { $0 == w }
        }
        freeSnaps.removeAll { s in pairs.contains { $0.0 == s } }

        for (s, w) in zip(freeSnaps, freeWins) { pairs.append((s, w)) }
        return pairs.sorted { $0.0 < $1.0 }
    }
}

enum ScreenGeometry {
    /// Keeps a frame on a connected display. If it barely overlaps any screen
    /// (e.g. saved on a monitor that's now unplugged), moves it to the first screen
    /// and shrinks it to fit.
    static func fit(_ frame: CGRect, into screens: [CGRect]) -> CGRect {
        guard let main = screens.first else { return frame }
        let visible = screens.map { $0.intersection(frame) }.filter { !$0.isNull }
            .map { $0.width * $0.height }.max() ?? 0
        if visible >= frame.width * frame.height * 0.5 { return frame }

        let size = CGSize(width: min(frame.width, main.width), height: min(frame.height, main.height))
        let origin = CGPoint(x: main.minX + (main.width - size.width) / 2,
                             y: main.minY + (main.height - size.height) / 2)
        return CGRect(origin: origin, size: size)
    }

    /// Visible screen frames converted to Accessibility (top-left origin) coordinates.
    @MainActor static func axVisibleFrames() -> [CGRect] {
        guard let primaryHeight = NSScreen.screens.first?.frame.maxY else { return [] }
        return NSScreen.screens.map { s in
            let f = s.visibleFrame
            return CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)
        }
    }
}

// MARK: - Accessibility-backed window control

@MainActor
enum WindowManager {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt and opens Privacy & Security ▸ Accessibility.
    static func requestAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Captures the current windows of the given apps (or every regular app when nil).
    static func capture(bundleIDs: [String]? = nil) -> [WindowSnapshot] {
        guard isTrusted else { return [] }
        let wanted = bundleIDs.map(Set.init)
        var result: [WindowSnapshot] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && !app.isHidden {
            guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                  wanted?.contains(id) ?? true else { continue }
            for window in windows(pid: app.processIdentifier) {
                guard let frame = frame(of: window) else { continue }
                result.append(WindowSnapshot(bundleID: id, title: title(of: window), frame: frame))
            }
        }
        return result
    }

    /// Moves windows back into place, waiting (up to `timeout`) for freshly
    /// launched apps to open their windows.
    static func restore(_ snapshots: [WindowSnapshot], timeout: Duration = .seconds(8)) async {
        guard isTrusted, !snapshots.isEmpty else { return }
        let screens = ScreenGeometry.axVisibleFrames()
        var pending = Dictionary(grouping: snapshots, by: \.bundleID)
        let deadline = ContinuousClock.now + timeout

        while !pending.isEmpty, ContinuousClock.now < deadline {
            for (bundleID, saved) in pending {
                guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
                      app.isFinishedLaunching else { continue }
                let live = windows(pid: app.processIdentifier)
                // Wait until the app shows as many windows as we saved (or at least one at the deadline).
                guard !live.isEmpty, live.count >= saved.count || ContinuousClock.now + .milliseconds(500) >= deadline
                else { continue }

                for (s, w) in WindowMatcher.assign(snapshots: saved, liveTitles: live.map(title(of:))) {
                    setFrame(ScreenGeometry.fit(saved[s].frame, into: screens), of: live[w])
                }
                pending[bundleID] = nil
            }
            if !pending.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
        }
    }

    // MARK: AX helpers

    private static func windows(pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let list = value as? [AXUIElement] else { return [] }
        return list.filter { window in
            (attribute(window, kAXSubroleAttribute) as? String) == (kAXStandardWindowSubrole as String)
                && (attribute(window, kAXMinimizedAttribute) as? Bool) != true
        }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func title(of window: AXUIElement) -> String? {
        attribute(window, kAXTitleAttribute) as? String
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        guard let posRef = attribute(window, kAXPositionAttribute),
              let sizeRef = attribute(window, kAXSizeAttribute),
              CFGetTypeID(posRef) == AXValueGetTypeID(), CFGetTypeID(sizeRef) == AXValueGetTypeID()
        else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(posRef as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    private static func setFrame(_ frame: CGRect, of window: AXUIElement) {
        var point = frame.origin, size = frame.size
        guard let pos = AXValueCreate(.cgPoint, &point), let sz = AXValueCreate(.cgSize, &size) else { return }
        // Size → position → size: apps clamp size to the *current* display,
        // so resizing again after the move makes cross-display moves stick.
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sz)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, pos)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sz)
    }
}
