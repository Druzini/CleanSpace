import Foundation

/// What someone does on their Mac, in the words the setup shows them.
enum Interest: String, Codable, CaseIterable, Identifiable {
    case web, coding, studying, writing, creative, music, watching, games, chat
    var id: String { rawValue }

    var title: String {
        switch self {
        case .web: "You work in the browser"
        case .coding: "You write code"
        case .studying: "You're learning something"
        case .writing: "You write and organize"
        case .creative: "You make videos and images"
        case .music: "Music is part of your day"
        case .watching: "You watch shows and movies"
        case .games: "You play games"
        case .chat: "You keep in touch"
        }
    }

    /// For the menu that adds a missing one.
    var shortTitle: String {
        switch self {
        case .web: "Browser"
        case .coding: "Code"
        case .studying: "Studies"
        case .writing: "Writing"
        case .creative: "Video & Images"
        case .music: "Music"
        case .watching: "Shows & Movies"
        case .games: "Games"
        case .chat: "Chat & Calls"
        }
    }

    var symbol: String {
        switch self {
        case .web: "globe"
        case .coding: "chevron.left.forwardslash.chevron.right"
        case .studying: "graduationcap"
        case .writing: "doc.text"
        case .creative: "wand.and.rays"
        case .music: "music.note"
        case .watching: "play.tv"
        case .games: "gamecontroller"
        case .chat: "bubble.left.and.bubble.right"
        }
    }

    /// What an app says about its user. Names win over the App Store category,
    /// which is often missing or wrong (Synthesia is a piano, BlueJ teaches Java).
    static func of(_ app: AppUse) -> Interest? {
        let name = app.name.lowercased()
        func named(_ list: [String]) -> Bool { list.contains { name == $0 || name.hasPrefix($0 + " ") } }
        if named(["google chrome", "safari", "firefox", "arc", "brave browser", "microsoft edge", "opera", "vivaldi", "orion", "zen"]) { return .web }
        if named(["xcode", "visual studio code", "android studio", "bluej", "cursor", "zed", "intellij idea", "pycharm", "webstorm",
                  "sublime text", "github desktop", "github copilot", "docker", "terminal", "iterm", "warp", "claude", "postman"]) { return .coding }
        if named(["spotify", "music", "synthesia", "garageband", "logic pro", "ableton live", "youtube music", "musescore"]) { return .music }
        if named(["zoom.us", "zoom", "microsoft teams", "whatsapp", "telegram", "slack", "discord", "messages", "facetime", "signal"]) { return .chat }
        if named(["tv", "netflix", "youtube", "vlc", "iina", "plex", "infuse", "disney+", "prime video"]) { return .watching }
        if named(["capcut", "final cut pro", "imovie", "davinci resolve", "figma", "photoshop", "adobe photoshop", "canva", "blender", "pixelmator pro"]) { return .creative }
        if named(["notes", "notion", "obsidian", "pages", "microsoft word", "google docs", "bear", "craft", "ulysses"]) { return .writing }
        if named(["anki", "quizlet", "duolingo"]) { return .studying }
        if named(["geforcenow", "nvidia geforce now", "steam", "epic games launcher", "battle.net"]) { return .games }
        switch app.category {
        case "Developer Tools": return .coding
        case "Games": return .games
        case "Music": return .music
        case "Social Networking": return .chat
        case "Education": return app.name == "Tips" ? nil : .studying
        case "Video", "Photography", "Graphics Design": return .creative
        case "Entertainment": return .watching
        default: return nil
        }
    }
}

/// One line of "this is how I see you". The user can switch it off or make it the main one.
struct ProfileLine: Codable, Equatable, Identifiable {
    var interest: Interest
    /// 0 … 1, against the strongest interest.
    var weight: Double
    /// The apps it was read from, most used first.
    var apps: [String]
    /// Nothing in the last weeks: shown, but off until the user says otherwise.
    var isOld = false
    var isOn = true
    var id: Interest { interest }
}

struct UserProfile: Codable, Equatable {
    var lines: [ProfileLine]

    /// The interests that count, strongest first.
    var active: [Interest] { lines.filter(\.isOn).map(\.interest) }
    var missing: [Interest] { Interest.allCases.filter { i in !lines.contains { $0.interest == i } } }

    mutating func add(_ interest: Interest) {
        guard !lines.contains(where: { $0.interest == interest }) else { return }
        lines.append(ProfileLine(interest: interest, weight: 0.5, apps: []))
    }

    /// Puts a line first (and on).
    mutating func makeMain(_ interest: Interest) {
        guard let i = lines.firstIndex(where: { $0.interest == interest }) else { return }
        var line = lines.remove(at: i)
        line.isOn = true
        lines.insert(line, at: 0)
    }

    /// Half a point is lost every three weeks, so last week counts more than last season.
    static func score(_ use: AppUse, now: Date) -> Double {
        use.days.reduce(0) { $0 + pow(0.5, max(0, now.timeIntervalSince($1)) / (21 * 86_400)) }
    }

    /// Opens once a day, every day, with the Mac: a helper, not something its owner uses.
    static func opensByItself(_ use: AppUse) -> Bool {
        Interest.of(use) == nil && use.days.count >= 10 && use.opensPerDay < 1.6
    }

    static func make(from apps: [AppUse], now: Date = Date()) -> UserProfile {
        let groups = Dictionary(grouping: apps.filter { Interest.of($0) != nil }) { Interest.of($0)! }
        let scored = groups.compactMap { interest, uses -> (Interest, Double, [AppUse], Bool)? in
            let days = Set(uses.flatMap(\.days).map { Calendar.current.startOfDay(for: $0) })
            // One afternoon with an app says nothing.
            guard days.count >= 2 else { return nil }
            let sorted = uses.sorted { score($0, now: now) > score($1, now: now) }
            let last = days.max() ?? .distantPast
            return (interest, uses.reduce(0) { $0 + score($1, now: now) }, sorted, now.timeIntervalSince(last) > 45 * 86_400)
        }
        let top = scored.map(\.1).max() ?? 1
        let lines = scored
            .sorted { a, b in a.3 != b.3 ? !a.3 : a.1 != b.1 ? a.1 > b.1 : a.0.rawValue < b.0.rawValue }
            .map { ProfileLine(interest: $0.0, weight: $0.1 / top, apps: $0.2.prefix(4).map(\.name), isOld: $0.3, isOn: !$0.3) }
        return UserProfile(lines: lines)
    }
}
