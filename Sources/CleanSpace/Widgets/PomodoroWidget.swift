import SwiftUI
import AppKit
import UserNotifications

// MARK: - Plan (pure, unit-tested)

enum PomodoroPhase: String, Codable { case idle, focus, rest, longRest }

enum PomodoroPlan {
    /// What comes after a phase ends. `done` counts focus sessions finished today,
    /// including the one that just ended.
    static func next(after phase: PomodoroPhase, done: Int, longEvery: Int = 4) -> PomodoroPhase {
        switch phase {
        case .focus: longEvery > 0 && done > 0 && done % longEvery == 0 ? .longRest : .rest
        case .rest, .longRest, .idle: .idle
        }
    }

    static func minutes(for phase: PomodoroPhase, focus: Double, rest: Double, longRest: Double) -> Double {
        switch phase {
        case .focus, .idle: focus
        case .rest: rest
        case .longRest: longRest
        }
    }
}

// MARK: - Timer

/// One app-wide timer: it keeps running while you switch styles, across
/// sleep, and across quitting and reopening CleanSpace.
@MainActor
final class PomodoroTimer: ObservableObject {
    static let shared = PomodoroTimer()

    @Published private(set) var phase: PomodoroPhase = .idle
    @Published private(set) var remaining: TimeInterval = 25 * 60
    @Published private(set) var total: TimeInterval = 25 * 60
    @Published private(set) var isRunning = false
    @Published private(set) var sessionsToday = 0
    @Published private(set) var endDate: Date?

    private var timer: Timer?
    private var settings = (focus: 25.0, rest: 5.0, longRest: 15.0)
    private let defaults = AppEnvironment.defaults

    private struct Saved: Codable {
        var phase: PomodoroPhase
        var total: TimeInterval
        var remaining: TimeInterval
        var endDate: Date?
        var focus: Double, rest: Double, longRest: Double
    }

    private init() {
        if defaults.string(forKey: "pomodoro.day") == Self.today {
            sessionsToday = defaults.integer(forKey: "pomodoro.count")
        }
        restore()
    }

    var progress: Double { total > 0 ? 1 - remaining / total : 0 }

    func start(focusMinutes: Double, restMinutes: Double, longRestMinutes: Double = 15) {
        settings = (focusMinutes, restMinutes, longRestMinutes)
        Self.askForNotifications()
        begin(.focus)
    }

    func pause() {
        guard isRunning, let endDate else { return }
        remaining = max(0, endDate.timeIntervalSinceNow)
        self.endDate = nil
        isRunning = false
        timer?.invalidate()
        Self.cancelNotification()
        save()
    }

    func resume() {
        guard !isRunning, phase != .idle else { return }
        endDate = Date().addingTimeInterval(remaining)
        isRunning = true
        startTicking()
        scheduleNotification()
        save()
    }

    func reset(focusMinutes: Double) {
        timer?.invalidate()
        phase = .idle
        isRunning = false
        endDate = nil
        total = focusMinutes * 60
        remaining = total
        Self.cancelNotification()
        save()
    }

    /// Idle and showing the wrong length after a settings change: show the new one.
    func prepare(focusMinutes: Double) {
        if phase == .idle && total != focusMinutes * 60 { reset(focusMinutes: focusMinutes) }
    }

    func skip() { finishPhase(sound: false) }

    private func begin(_ next: PomodoroPhase) {
        phase = next
        total = PomodoroPlan.minutes(for: next, focus: settings.focus, rest: settings.rest, longRest: settings.longRest) * 60
        remaining = total
        endDate = Date().addingTimeInterval(total)
        isRunning = true
        startTicking()
        scheduleNotification()
        save()
    }

    private func startTicking() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        guard let endDate else { return }
        remaining = max(0, endDate.timeIntervalSinceNow)
        if remaining <= 0 { finishPhase(sound: true) }
    }

    private func finishPhase(sound: Bool) {
        timer?.invalidate()
        Self.cancelNotification()
        if sound { NSSound(named: phase == .focus ? "Glass" : "Hero")?.play() }
        if phase == .focus {
            if defaults.string(forKey: "pomodoro.day") != Self.today { sessionsToday = 0 }
            sessionsToday += 1
            defaults.set(Self.today, forKey: "pomodoro.day")
            defaults.set(sessionsToday, forKey: "pomodoro.count")
        }
        let next = PomodoroPlan.next(after: phase, done: sessionsToday)
        if next == .idle {
            reset(focusMinutes: settings.focus)
        } else {
            begin(next)
        }
    }

    // MARK: Saving

    private func save() {
        let saved = Saved(phase: phase, total: total, remaining: remaining, endDate: endDate,
                          focus: settings.focus, rest: settings.rest, longRest: settings.longRest)
        defaults.set(try? JSONEncoder().encode(saved), forKey: "pomodoro.state")
    }

    /// Picks up where the last run left off; a phase that ended meanwhile is finished.
    private func restore() {
        guard let data = defaults.data(forKey: "pomodoro.state"),
              let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.phase != .idle else { return }
        settings = (saved.focus, saved.rest, saved.longRest)
        phase = saved.phase
        total = saved.total
        if let end = saved.endDate {
            endDate = end
            remaining = max(0, end.timeIntervalSinceNow)
            isRunning = true
            if remaining <= 0 { finishPhase(sound: false) } else { startTicking() }
        } else {
            remaining = saved.remaining
        }
    }

    // MARK: Notifications

    private static func askForNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Scheduled up front, so it arrives on time even if the app is busy or asleep.
    private func scheduleNotification() {
        guard let endDate else { return }
        let content = UNMutableNotificationContent()
        switch phase {
        case .focus:
            content.title = "Focus session done"
            content.body = PomodoroPlan.next(after: .focus, done: sessionsToday + 1) == .longRest
                ? "Nice work. Take a long break." : "Take a short break."
        case .rest, .longRest:
            content.title = "Break's over"
            content.body = "Ready for the next focus session?"
        case .idle: return
        }
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, endDate.timeIntervalSinceNow), repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "pomodoro", content: content, trigger: trigger))
    }

    private static func cancelNotification() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["pomodoro"])
    }

    private static var today: String {
        Date().formatted(.iso8601.year().month().day())
    }
}

// MARK: - Views

struct PomodoroWidget: View {
    let widget: WidgetInstance
    @ObservedObject private var timer = PomodoroTimer.shared

    private var focus: Double { Double(widget.string("focus", "25")) ?? 25 }
    private var rest: Double { Double(widget.string("rest", "5")) ?? 5 }
    private var goal: Int { Int(widget.string("goal", "8")) ?? 8 }

    var body: some View {
        PomodoroContent(phase: timer.phase, remaining: timer.remaining, progress: timer.progress,
                        isRunning: timer.isRunning, sessions: timer.sessionsToday, goal: goal,
                        endDate: timer.endDate, size: widget.size.design,
                        playPause: playPause, reset: { timer.reset(focusMinutes: focus) }, skip: timer.skip)
            .onAppear { timer.prepare(focusMinutes: focus) }
            .onChange(of: focus) { _, minutes in timer.prepare(focusMinutes: minutes) }
    }

    private func playPause() {
        switch (timer.phase, timer.isRunning) {
        case (.idle, _): timer.start(focusMinutes: focus, restMinutes: rest)
        case (_, true): timer.pause()
        case (_, false): timer.resume()
        }
    }
}

struct PomodoroContent: View {
    let phase: PomodoroPhase
    let remaining: TimeInterval
    let progress: Double
    let isRunning: Bool
    let sessions: Int
    var goal = 8
    var endDate: Date?
    let size: WidgetSize
    var playPause: () -> Void = {}
    var reset: () -> Void = {}
    var skip: () -> Void = {}
    @Environment(\.widgetTheme) private var theme

    private var isSmall: Bool { size.w < 4 && size.h < 4 }
    private var isLarge: Bool { size.h >= 4 }

    /// Focus in the primary color, breaks in the calmer tertiary one.
    private var resting: Bool { phase == .rest || phase == .longRest }
    private var color: Color { resting ? theme.m3.tertiary : theme.m3.primary }
    private var container: Color { resting ? theme.m3.tertiaryContainer : theme.m3.primaryContainer }
    private var onContainer: Color { resting ? theme.m3.onTertiaryContainer : theme.m3.onPrimaryContainer }

    var body: some View {
        Group {
            if isSmall {
                ring(line: 9, timeSize: 30).padding(2).overlay(alignment: .bottomTrailing) { playButton(30) }
            } else if isLarge {
                VStack(spacing: 12) {
                    M3Header(title: title, symbol: resting ? "cup.and.saucer.fill" : "timer") {
                        Text(subtitle).font(theme.type.body(11, .medium)).foregroundStyle(theme.m3.onSurfaceVariant).lineLimit(1)
                    }
                    ring(line: 12, timeSize: 48).padding(.horizontal, 16)
                    controls(big: true)
                    dots
                }
            } else {
                HStack(spacing: 16) {
                    ring(line: 10, timeSize: 30).aspectRatio(1, contentMode: .fit)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title).font(theme.type.title(17)).foregroundStyle(theme.m3.onSurface)
                        Text(subtitle).font(theme.type.body(11, .medium)).foregroundStyle(theme.m3.onSurfaceVariant).lineLimit(2)
                        Spacer(minLength: 0)
                        controls(big: false)
                        dots
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var title: String {
        switch phase {
        case .idle: sessions > 0 ? "Next session" : "Ready to focus"
        case .focus: isRunning ? "Focus" : "Paused"
        case .rest: "Short break"
        case .longRest: "Long break"
        }
    }

    private var subtitle: String {
        if let endDate, isRunning { return "Ends at " + endDate.formatted(date: .omitted, time: .shortened) }
        if phase == .idle { return sessions >= goal ? "Goal reached. Well done." : "\(max(0, goal - sessions)) to go today" }
        return "Press play to carry on"
    }

    /// Material's wavy ring: it ripples while the clock runs and lies flat when paused.
    private func ring(line: CGFloat, timeSize: CGFloat) -> some View {
        ZStack {
            M3WavyRing(progress: phase == .idle ? 0 : max(progress, 0.002), lineWidth: line, color: color,
                       wavy: isRunning)
                .animation(.linear(duration: 0.5), value: progress)
            VStack(spacing: 2) {
                Text(Self.clock(remaining))
                    .font(theme.type.display(timeSize, .bold))
                    .foregroundStyle(theme.m3.onSurface)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(.numericText(countsDown: true))
                if !isSmall || phase != .idle {
                    Text(phase == .idle ? "\(sessions) today" : title)
                        .font(theme.type.label(max(9, timeSize * 0.22), .bold))
                        .foregroundStyle(onContainer)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill(container))
                        .lineLimit(1).fixedSize()
                }
            }
            .padding(line * 1.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func controls(big: Bool) -> some View {
        HStack(spacing: big ? 14 : 10) {
            if big { Spacer(minLength: 0) }
            M3IconButton(symbol: "arrow.counterclockwise", size: big ? 42 : 32, action: reset)
                .disabled(phase == .idle).opacity(phase == .idle ? 0.5 : 1).help("Start over")
            playButton(big ? 54 : 40)
            M3IconButton(symbol: "forward.end.fill", size: big ? 42 : 32, action: skip)
                .disabled(phase == .idle).opacity(phase == .idle ? 0.5 : 1)
                .help(phase == .focus ? "Skip to the break" : "Skip the break")
            if big { Spacer(minLength: 0) }
        }
    }

    /// A circle when stopped, a wider rounded square while running, like Material's play button.
    private func playButton(_ side: CGFloat) -> some View {
        Button(action: playPause) {
            Image(systemName: isRunning ? "pause.fill" : "play.fill")
                .font(.system(size: side * 0.38, weight: .bold))
                .foregroundStyle(resting ? theme.m3.onTertiaryContainer : theme.m3.onPrimary)
                .frame(width: side * (isRunning ? 1.25 : 1), height: side)
                .background(RoundedRectangle(cornerRadius: isRunning ? side * 0.32 : side / 2, style: .continuous)
                    .fill(resting ? theme.m3.tertiaryContainer : theme.m3.primary))
                .neonGlow(color, radius: 6)
                .animation(.spring(duration: 0.35, bounce: 0.3), value: isRunning)
        }
        .buttonStyle(.plain)
        .help(isRunning ? "Pause" : phase == .idle ? "Start focusing" : "Resume")
    }

    /// Today's sessions against the goal, as little cookies.
    private var dots: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(goal, 1), id: \.self) { i in
                ExpressiveShape(kind: .cookie4)
                    .fill(i < sessions ? theme.m3.primary : theme.m3.surfaceContainerHighest)
                    .frame(width: 10, height: 10)
                    .neonGlow(i < sessions ? theme.m3.primary : .clear, radius: 3)
            }
            if sessions > goal {
                Text("+\(sessions - goal)").font(theme.type.label(10, .bold)).foregroundStyle(theme.m3.primary)
            }
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
