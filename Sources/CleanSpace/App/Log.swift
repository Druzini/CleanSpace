import os

/// Unified logging. View live with:
///     log stream --predicate 'subsystem == "app.cleanspace.CleanSpace"' --level info
/// Settings ▸ Diagnostics shows the recent entries too.
enum Log {
    static let subsystem = "app.cleanspace.CleanSpace"
    static let takeover = Logger(subsystem: subsystem, category: "takeover")
    static let style = Logger(subsystem: subsystem, category: "style")
    static let watchdog = Logger(subsystem: subsystem, category: "watchdog")
    static let app = Logger(subsystem: subsystem, category: "app")
    static let media = Logger(subsystem: subsystem, category: "media")
    static let mail = Logger(subsystem: subsystem, category: "mail")
}
