import Foundation

/// Where CleanSpace keeps its data. Normally the user's Application Support
/// folder and standard UserDefaults; tools such as `--snapshot` swap in a
/// throwaway location so they never touch the user's real setup.
enum AppEnvironment {
    static var defaults: UserDefaults = .standard

    /// The real data folder, even while a sandbox is in use.
    static let userSupportDirectory = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("CleanSpace", isDirectory: true)

    static var supportDirectory: URL = userSupportDirectory

    /// Redirects all storage to `directory` and an empty, private defaults suite.
    static func useSandbox(at directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        supportDirectory = directory
        let suite = "app.cleanspace.sandbox.\(ProcessInfo.processInfo.processIdentifier)"
        let sandboxDefaults = UserDefaults(suiteName: suite)!
        sandboxDefaults.removePersistentDomain(forName: suite)
        defaults = sandboxDefaults
    }

    /// Creates (if needed) and returns the data folder.
    static func dataDirectory() -> URL {
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        return supportDirectory
    }
}
