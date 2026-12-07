import AppKit

/// Picks a mode from the command line before any UI starts.
///
///     CleanSpace                      normal app
///     CleanSpace --snapshot [...]     render Styles to PNG and exit (see SnapshotTool)
///     CleanSpace --watchdog <pid>     restore macOS if <pid> dies without a clean quit
@main
enum Entry {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if let i = args.firstIndex(of: "--snapshot") {
            exit(MainActor.assumeIsolated { SnapshotTool.run(Array(args[(i + 1)...])) })
        }
        if let i = args.firstIndex(of: "--watchdog"), i + 1 < args.count, let pid = Int32(args[i + 1]) {
            exit(MainActor.assumeIsolated { TakeoverWatchdog.watch(parent: pid) })
        }
        CleanSpaceApp.main()
    }
}
