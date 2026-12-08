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
                        endDate: timer.endDate, size: widget.size,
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

    /// Focus in the widget's color, breaks in calm green.
    private var color: Color {
        switch phase {
        case .rest, .longRest: Color(hex: "#30D158")!
        default: theme.hue
        }
    }

    /// The phase color for text: darker on light surfaces so it stays readable.
    private var ink: Color { theme.isLight ? color.mixed(with: .black, by: 0.3) : color }

    var body: some View {
        Group {
            if isSmall {
                ring(line: 7, timeSize: 30).padding(3).overlay(alignment: .bottomTrailing) { playButton(28) }
            } else if isLarge {
                VStack(spacing: 12) {
                    header
                    ring(line: 12, timeSize: 54).padding(.horizontal, 20)
                    controls(big: true)
                    dots
                }
            } else {
                HStack(spacing: 16) {
                    ring(line: 8, timeSize: 30).aspectRatio(1, contentMode: .fit)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(title).font(.headline).foregroundStyle(ink).neonGlow(color, radius: 4)
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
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

    private var header: some View {
        HStack {
            Label(title, systemImage: phase == .idle || phase == .focus ? "timer" : "cup.and.saucer.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink).neonGlow(color, radius: 4)
            Spacer()
            Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func ring(line: CGFloat, timeSize: CGFloat) -> some View {
        ZStack {
            Circle().stroke(color.opacity(0.16), lineWidth: line)
            Circle()
                .trim(from: 0, to: phase == .idle ? 0 : max(progress, 0.002))
                .stroke(AngularGradient(colors: [color.opacity(0.55), color], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(360 * max(progress, 0.01))),
                        style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.5), value: progress)
                .neonGlow(color, radius: 6)
            VStack(spacing: 0) {
                Text(Self.clock(remaining))
                    .font(theme.hero(timeSize, weight: .light))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .neonGlow(.white, radius: 3)
                if !isSmall || phase != .idle {
                    Text(phase == .idle ? "\(sessions) today" : title)
                        .font(.system(size: max(9, timeSize * 0.24), weight: .semibold))
                        .foregroundStyle(phase == .idle ? Color.secondary : ink)
                        .textCase(.uppercase)
                }
            }
            .padding(line * 1.6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func controls(big: Bool) -> some View {
        HStack(spacing: big ? 22 : 14) {
            if big { Spacer(minLength: 0) }
            Button(action: reset) { Image(systemName: "arrow.counterclockwise") }
                .disabled(phase == .idle).help("Start over")
            playButton(big ? 46 : 34)
            Button(action: skip) { Image(systemName: "forward.end.fill") }
                .disabled(phase == .idle).help(phase == .focus ? "Skip to the break" : "Skip the break")
            if big { Spacer(minLength: 0) }
        }
        .font(.system(size: big ? 16 : 13, weight: .semibold))
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    private func playButton(_ side: CGFloat) -> some View {
        Button(action: playPause) {
            Image(systemName: isRunning ? "pause.fill" : "play.fill")
                .font(.system(size: side * 0.38, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: side, height: side)
                .background(color, in: Circle())
                .shadow(color: color.opacity(0.45), radius: 6, y: 2)
                .neonGlow(color, radius: 6)
        }
        .buttonStyle(.plain)
        .help(isRunning ? "Pause" : phase == .idle ? "Start focusing" : "Resume")
    }

    /// Today's sessions against the goal.
    private var dots: some View {
        HStack(spacing: 5) {
            ForEach(0..<max(goal, 1), id: \.self) { i in
                Circle()
                    .fill(i < sessions ? theme.hue : Color.primary.opacity(0.15))
                    .frame(width: 7, height: 7)
                    .neonGlow(i < sessions ? theme.hue : .clear, radius: 3)
            }
            if sessions > goal { Text("+\(sessions - goal)").font(.caption2.weight(.bold)).foregroundStyle(theme.ink) }
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
