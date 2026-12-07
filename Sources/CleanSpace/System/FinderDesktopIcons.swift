import Foundation

/// Shows/hides Finder's own desktop icons so CleanSpace's layer replaces them.
/// Uses the documented `CreateDesktop` Finder default; requires a Finder restart.
enum FinderDesktopIcons {
    static var areVisible: Bool {
        let value = CFPreferencesCopyAppValue("CreateDesktop" as CFString, "com.apple.finder" as CFString)
        return (value as? Bool) ?? true
    }

    static func setVisible(_ visible: Bool) {
        run("/usr/bin/defaults", ["write", "com.apple.finder", "CreateDesktop", "-bool", visible ? "true" : "false"])
        run("/usr/bin/killall", ["Finder"])
    }

    private static func run(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        try? p.run()
        p.waitUntilExit()
    }
}
