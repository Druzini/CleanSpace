import SwiftUI
import AppKit

/// One app-wide Pomodoro timer, so it keeps running while you switch styles.
@MainActor
final class PomodoroTimer: ObservableObject {
    static let shared = PomodoroTimer()

    enum Phase: String { case idle, focus, rest }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var remaining: TimeInterval = 25 * 60
    @Published private(set) var total: TimeInterval = 25 * 60
    @Published private(set) var isRunning = false
    @Published private(set) var sessionsToday = 0

    private var endDate: Date?
    private var timer: Timer?
    private var restMinutes = 5.0
    private let defaults = AppEnvironment.defaults

    private init() {
        if defaults.string(forKey: "pomodoro.day") == Self.today {
            sessionsToday = defaults.integer(forKey: "pomodoro.count")
        }
    }

    var progress: Double { total > 0 ? 1 - remaining / total : 0 }

    func start(focusMinutes: Double, restMinutes: Double) {
        self.restMinutes = restMinutes
        begin(.focus, minutes: focusMinutes)
    }

    func pause() {
        guard isRunning, let endDate else { return }
        remaining = max(0, endDate.timeIntervalSinceNow)
        self.endDate = nil
        isRunning = false
        timer?.invalidate()
    }

    func resume() {
        guard !isRunning, phase != .idle else { return }
        endDate = Date().addingTimeInterval(remaining)
        isRunning = true
        startTicking()
    }

    func reset(focusMinutes: Double) {
        timer?.invalidate()
        phase = .idle
        isRunning = false
        endDate = nil
        total = focusMinutes * 60
        remaining = total
    }

    func skip() { finishPhase() }

    private func begin(_ phase: Phase, minutes: Double) {
        self.phase = phase
        total = minutes * 60
        remaining = total
        endDate = Date().addingTimeInterval(total)
        isRunning = true
        startTicking()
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
        if remaining <= 0 { finishPhase() }
    }

    private func finishPhase() {
        timer?.invalidate()
        NSSound(named: "Glass")?.play()
        if phase == .focus {
            if defaults.string(forKey: "pomodoro.day") != Self.today { sessionsToday = 0 }
            sessionsToday += 1
            defaults.set(Self.today, forKey: "pomodoro.day")
            defaults.set(sessionsToday, forKey: "pomodoro.count")
            begin(.rest, minutes: restMinutes)
        } else {
            phase = .idle
            isRunning = false
            endDate = nil
            remaining = total
        }
    }

    private static var today: String {
        Date().formatted(.iso8601.year().month().day())
    }
}

struct PomodoroWidget: View {
    let widget: WidgetInstance
    @ObservedObject private var timer = PomodoroTimer.shared
    @Environment(\.colorScheme) private var scheme

    private var focus: Double { Double(widget.string("focus", "25")) ?? 25 }
    private var rest: Double { Double(widget.string("rest", "5")) ?? 5 }
    private var large: Bool { widget.size.h >= 4 }

    var body: some View {
        VStack(spacing: large ? 14 : 8) {
            if large {
                WidgetHeader(title: "Focus Timer", systemImage: "timer") {
                    Text(String(repeating: "●", count: min(timer.sessionsToday, 8)))
                        .font(.caption).foregroundStyle(.tint)
                }
            }
            ZStack {
                Circle().stroke(.secondary.opacity(0.25), lineWidth: large ? 10 : 6)
                Circle()
                    .trim(from: 0, to: timer.phase == .idle ? 0 : timer.progress)
                    .stroke(timer.phase == .rest ? Color.green : Color.accentColor,
                            style: StrokeStyle(lineWidth: large ? 10 : 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.5), value: timer.progress)
                VStack(spacing: 2) {
                    Text(timeText)
                        .font(.system(size: large ? 46 : 26, weight: .light, design: .rounded))
                        .monospacedDigit()
                    Text(phaseText).font(large ? .subheadline : .caption2).foregroundStyle(.secondary)
                }
            }
            .padding(large ? 8 : 2)
            .frame(maxHeight: .infinity)

            HStack(spacing: large ? 18 : 10) {
                Button { timer.reset(focusMinutes: focus) } label: { Image(systemName: "arrow.counterclockwise") }
                    .disabled(timer.phase == .idle)
                Button(action: playPause) {
                    Image(systemName: timer.isRunning ? "pause.fill" : "play.fill")
                        .font(large ? .title2 : .body)
                }
                Button { timer.skip() } label: { Image(systemName: "forward.end.fill") }
                    .disabled(timer.phase == .idle)
            }
            .buttonStyle(.borderless)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { if timer.phase == .idle { timer.reset(focusMinutes: focus) } }
    }

    private var timeText: String {
        let s = Int(timer.remaining.rounded(.up))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    private var phaseText: String {
        switch timer.phase {
        case .idle: timer.sessionsToday > 0 ? "\(timer.sessionsToday) today" : "Ready"
        case .focus: timer.isRunning ? "Focus" : "Paused"
        case .rest: "Break"
        }
    }

    private func playPause() {
        switch (timer.phase, timer.isRunning) {
        case (.idle, _): timer.start(focusMinutes: focus, restMinutes: rest)
        case (_, true): timer.pause()
        case (_, false): timer.resume()
        }
    }
}
