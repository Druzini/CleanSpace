import AppKit

/// One saved browser window: which browser and its tabs, left to right.
struct BrowserWindowTabs: Codable, Hashable {
    var browser: String
    var urls: [URL]
}

/// Saves and reopens browser windows and tabs for Workspaces. Chrome, Edge,
/// Brave and Safari; incognito windows are never saved. Reopening skips tabs
/// that are already open, so activating a workspace twice doesn't double them.
enum BrowserTabs {
    struct Browser: Hashable {
        let id: String
        let name: String
        let safari: Bool
    }

    static let supported: [Browser] = [
        Browser(id: "com.google.Chrome", name: "Chrome", safari: false),
        Browser(id: "com.microsoft.edgemac", name: "Edge", safari: false),
        Browser(id: "com.brave.Browser", name: "Brave", safari: false),
        Browser(id: "com.apple.Safari", name: "Safari", safari: true),
    ]

    static func browser(_ id: String) -> Browser? { supported.first { $0.id == id } }

    // MARK: Pure logic (unit-tested)

    /// Web pages and files only: no chrome://, about:blank, extensions…
    static func keepable(_ url: URL) -> Bool {
        ["http", "https", "file"].contains(url.scheme?.lowercased() ?? "")
    }

    /// "W" starts a window, every other line is a tab's address.
    static func parse(_ output: String, browser: String) -> [BrowserWindowTabs] {
        var windows: [BrowserWindowTabs] = []
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            if line == "W" {
                windows.append(BrowserWindowTabs(browser: browser, urls: []))
            } else if !windows.isEmpty, let url = URL(string: String(line)), keepable(url) {
                windows[windows.count - 1].urls.append(url)
            }
        }
        return windows.filter { !$0.urls.isEmpty }
    }

    static func key(_ url: URL) -> String {
        var s = url.absoluteString
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// What still needs opening: saved tabs that aren't open yet, window by window.
    static func plan(saved: [BrowserWindowTabs], open: Set<String>) -> [BrowserWindowTabs] {
        var seen = open
        return saved.compactMap { window in
            let urls = window.urls.filter { seen.insert(key($0)).inserted }
            return urls.isEmpty ? nil : BrowserWindowTabs(browser: window.browser, urls: urls)
        }
    }

    static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Opens one window with its tabs.
    static func openScript(_ window: BrowserWindowTabs, safari: Bool) -> String {
        guard let first = window.urls.first else { return "" }
        let rest = window.urls.dropFirst().map(\.absoluteString)
        if safari {
            return """
            tell application id "\(window.browser)"
                make new document with properties {URL:\(quoted(first.absoluteString))}
                tell front window
            \(rest.map { "        make new tab at end of tabs with properties {URL:\(quoted($0))}" }.joined(separator: "\n"))
                    set current tab to tab 1
                end tell
            end tell
            """
        }
        return """
        tell application id "\(window.browser)"
            set w to make new window
            set URL of active tab of w to \(quoted(first.absoluteString))
        \(rest.map { "    make new tab at end of tabs of w with properties {URL:\(quoted($0))}" }.joined(separator: "\n"))
            set active tab index of w to 1
        end tell
        """
    }

    static func readScript(_ browser: Browser) -> String {
        // Inside the browser's tell block "tab" means a browser tab, so the window check is per browser.
        let skip = browser.safari ? "false" : "(mode of w is \"incognito\")"
        return """
        if application id "\(browser.id)" is not running then return ""
        set out to ""
        tell application id "\(browser.id)"
            repeat with w in windows
                if not \(skip) then
                    set out to out & "W" & linefeed
                    repeat with t in tabs of w
                        set out to out & (URL of t) & linefeed
                    end repeat
                end if
            end repeat
        end tell
        return out
        """
    }

    // MARK: AppleScript (call off the main thread)

    struct CaptureResult {
        var windows: [BrowserWindowTabs] = []
        /// Browsers that refused Automation access.
        var denied: [String] = []
    }

    /// Every open (non-incognito) window of every running supported browser.
    static func capture() -> CaptureResult {
        var result = CaptureResult()
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        for browser in supported where running.contains(browser.id) {
            let (output, code) = PlayerScript.execute(readScript(browser))
            if code == -1743 { result.denied.append(browser.name); continue }
            result.windows += parse(output ?? "", browser: browser.id)
        }
        return result
    }

    /// Opens saved windows, skipping tabs already open in that browser.
    static func restore(_ saved: [BrowserWindowTabs]) {
        for browserID in Set(saved.map(\.browser)) {
            guard let browser = browser(browserID) else { continue }
            let open = Set(parse(PlayerScript.execute(readScript(browser)).0 ?? "", browser: browserID)
                .flatMap(\.urls).map(key))
            for window in plan(saved: saved.filter { $0.browser == browserID }, open: open) {
                let (_, code) = PlayerScript.execute(openScript(window, safari: browser.safari))
                if let code { Log.app.error("tabs: \(browser.name, privacy: .public) could not open a window (\(code, privacy: .public))") }
            }
        }
    }

    private static let queue = DispatchQueue(label: "app.cleanspace.tabs")

    static func captureAsync() async -> CaptureResult {
        await withCheckedContinuation { c in queue.async { c.resume(returning: capture()) } }
    }

    static func restoreAsync(_ saved: [BrowserWindowTabs]) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in queue.async { restore(saved); c.resume() } }
    }
}
