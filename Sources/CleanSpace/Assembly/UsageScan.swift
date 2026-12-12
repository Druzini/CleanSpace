import Foundation

/// How much one app is really used. Only the app and the days it was opened:
/// no files, no window titles, no content.
struct AppUse: Equatable, Sendable {
    let path: String
    let name: String
    let category: String
    var bundleID: String? = nil
    /// Days the app was opened, from Spotlight.
    var days: [Date]
    /// Times it was opened per day of use, ever. About 1 means it opens once, with the Mac.
    var opensPerDay: Double
}

enum UsageScan {
    /// Apps used in the last 90 days. Everything stays on this Mac.
    static func read(now: Date = Date()) -> [AppUse] {
        let since = now.addingTimeInterval(-90 * 86_400)
        return AppCatalog.scan().compactMap { app in
            guard let item = MDItemCreate(nil, app.path as CFString) else { return nil }
            let all = MDItemCopyAttribute(item, "kMDItemUsedDates" as CFString) as? [Date] ?? []
            let days = all.filter { $0 > since }
            guard !days.isEmpty else { return nil }
            let opens = (MDItemCopyAttribute(item, "kMDItemUseCount" as CFString) as? Int) ?? all.count
            return AppUse(path: app.path, name: app.name, category: app.category, bundleID: app.bundleID, days: days,
                          opensPerDay: Double(opens) / Double(all.count))
        }
    }
}
