import AppKit
import os

/// Measures a style switch the way the user feels it: from the request until the
/// main thread has drawn the new screen and gone idle (the first quiet run loop
/// after the change). Signposts mark the same span for Instruments.
@MainActor
enum StyleTiming {
    static let signposter = OSSignposter(subsystem: Log.subsystem, category: "style-switch")
    /// The last measurements, newest last (for the benchmark and Diagnostics).
    private(set) static var recent: [(id: String, ms: Double)] = []
    static var onMeasured: ((String, Double) -> Void)?
    /// Synchronous pieces of the current switch, in order.
    private static var parts: [String] = []

    /// Widgets that appeared (were built) during the current switch.
    static var appeared = 0

    static func part(_ name: String, _ ms: Double) { parts.append("\(name) \(Int(ms.rounded()))") }

    static func begin(_ id: String) {
        parts = []
        appeared = 0
        let start = CACurrentMediaTime()
        let state = signposter.beginInterval("switch", id: signposter.makeSignpostID(), "\(id, privacy: .public)")
        // Fires once, when the run loop is about to sleep: layout, drawing and the
        // Core Animation commit for the new style are done by then.
        var observer: CFRunLoopObserver?
        observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, 0) { _, _ in
            MainActor.assumeIsolated {
                let ms = (CACurrentMediaTime() - start) * 1000
                signposter.endInterval("switch", state)
                if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
                recent = Array((recent + [(id, ms)]).suffix(50))
                Log.style.notice("style \(id, privacy: .public) on screen in \(Int(ms)) ms")
                onMeasured?(id + "\t" + parts.joined(separator: ", ") + ", widgets built \(appeared)", ms)
            }
        }
        if let observer { CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes) }
    }
}

/// `--benchmark-styles`: switches through every style a few times, writes the
/// timings to benchmark-styles.txt in the data folder, and returns to the style
/// that was active.
@MainActor
enum StyleBenchmark {
    static func run(_ state: AppState, rounds: Int = 3) {
        let original = state.styles.activeID
        let ids = state.styles.styles.map(\.id)
        let order = Array(repeating: ids, count: rounds).flatMap { $0 } + [original]
        var lines: [String] = []
        StyleTiming.onMeasured = { id, ms in lines.append("\(id)\t\(Int(ms.rounded()))") }
        // Lines read "style<TAB>parts<TAB>total".
        func step(_ i: Int) {
            guard i < order.count else {
                StyleTiming.onMeasured = nil
                // The first switch runs while the app is still settling after launch.
                let times = lines.dropFirst().compactMap { Double($0.split(separator: "\t").last ?? "") }
                let sorted = times.sorted()
                let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
                let report = (lines + ["", "median\t\(Int(median))", "worst\t\(Int(sorted.last ?? 0))",
                                       "(first line is a warm-up and not counted)"]).joined(separator: "\n")
                let url = AppEnvironment.dataDirectory().appendingPathComponent("benchmark-styles.txt")
                try? report.write(to: url, atomically: true, encoding: .utf8)
                Log.style.notice("benchmark done: median \(Int(median)) ms, worst \(Int(sorted.last ?? 0)) ms")
                return
            }
            state.applyStyle(order[i], animated: !CommandLine.arguments.contains("--no-animation"))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { step(i + 1) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { step(0) }
    }
}
