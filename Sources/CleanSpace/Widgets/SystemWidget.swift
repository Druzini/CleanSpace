import SwiftUI
import AppKit
import Darwin
import IOKit.ps

// MARK: - Values (pure, unit-tested)

/// How hard macOS is squeezing memory, as `kern.memorystatus_vm_pressure_level` says.
enum MemoryPressure: Equatable {
    case normal, warning, critical

    init(level: Int32) {
        switch level {
        case 4...: self = .critical
        case 2...: self = .warning
        default: self = .normal
        }
    }

    var color: Color {
        switch self {
        case .normal: .green
        case .warning: .yellow
        case .critical: .red
        }
    }

    var label: String? {
        switch self {
        case .normal: nil
        case .warning: "Memory is tight"
        case .critical: "Memory is full"
        }
    }
}

struct BatteryState: Equatable {
    var percent: Int
    var charging: Bool
    var onPower: Bool
    /// Minutes to empty (on battery) or to full (charging); nil while macOS is still estimating.
    var minutesLeft: Int?

    /// "2:05 left", "Full in 0:40", "Charged", "On power".
    var line: String {
        if charging && percent < 100 {
            return minutesLeft.map { "Full in \(SystemFormat.duration(minutes: $0))" } ?? "Charging"
        }
        if onPower { return percent >= 95 ? "Charged" : "On power" }
        return minutesLeft.map { "\(SystemFormat.duration(minutes: $0)) left" } ?? "Estimating…"
    }
}

struct TopApp: Equatable, Identifiable {
    var path: String
    var name: String
    var cpu: Double
    var id: String { path }
}

/// One reading of the whole Mac, plus short histories for the graphs.
struct SystemSnapshot: Equatable {
    var cpu: Double = 0
    var cpuHistory: [Double] = []
    var memoryUsed: UInt64 = 0
    var memoryTotal: UInt64 = ProcessInfo.processInfo.physicalMemory
    var pressure: MemoryPressure = .normal
    var diskFree: Int64 = 0
    var diskTotal: Int64 = 0
    var battery: BatteryState?
    var netIn: Double = 0
    var netOut: Double = 0
    var netHistory: [Double] = []
    var topApps: [TopApp] = []
    var hot = false

    var memoryFraction: Double { Double(memoryUsed) / Double(max(memoryTotal, 1)) }
    var diskFraction: Double { diskTotal > 0 ? 1 - Double(diskFree) / Double(diskTotal) : 0 }

    /// Two minutes at one sample every two seconds.
    static let historyLength = 60

    static func appending(_ value: Double, to history: [Double]) -> [Double] {
        Array((history + [value]).suffix(historyLength))
    }
}

enum SystemFormat {
    /// "1:05" from 65 minutes.
    static func duration(minutes: Int) -> String {
        let m = max(0, minutes)
        return "\(m / 60):" + String(format: "%02d", m % 60)
    }

    /// "1.2 MB/s"; idle traffic reads "0 KB/s" rather than "Zero KB/s".
    static func rate(_ bytesPerSecond: Double) -> String {
        let n = Int64(max(0, bytesPerSecond))
        if n < 1_000 { return "0 KB/s" }
        return ByteCountFormatter.string(fromByteCount: n, countStyle: .decimal) + "/s"
    }

    static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .memory)
    }

    /// "10.4 of 16 GB": short enough for the narrow sizes.
    static func memory(used: UInt64, total: UInt64) -> String {
        let gb = 1_073_741_824.0
        let u = Double(used) / gb, t = Double(total) / gb
        let usedText = u >= 100 ? String(Int(u.rounded())) : String(format: "%.1f", u)
        return "\(usedText) of \(Int(t.rounded())) GB"
    }

    /// Small shares keep a decimal, so an idle app reads "0.3%" rather than "0%".
    static func share(_ fraction: Double) -> String {
        fraction < 0.01 ? String(format: "%.1f%%", max(fraction, 0) * 100) : percent(fraction)
    }

    static func percent(_ fraction: Double) -> String { "\(Int((min(max(fraction, 0), 1) * 100).rounded()))%" }

    /// The outermost .app around an executable, so helpers count toward their app:
    /// ".../Google Chrome.app/Contents/Frameworks/.../Helper.app/..." → ".../Google Chrome.app".
    static func appBundle(of executable: String) -> String? {
        guard let range = executable.range(of: ".app/") else { return nil }
        return String(executable[..<range.lowerBound]) + ".app"
    }
}

enum TopApps {
    /// Share of the whole Mac each app used between two readings of total CPU time
    /// (seconds per app path), busiest first.
    static func rank(previous: [String: Double], current: [String: Double], interval: Double,
                     cores: Int, limit: Int = 5) -> [(path: String, cpu: Double)] {
        guard interval > 0, cores > 0 else { return [] }
        return current.compactMap { path, time -> (String, Double)? in
            guard let before = previous[path], time > before else { return nil }
            let share = (time - before) / interval / Double(cores)
            return share >= 0.0005 ? (path, min(share, 1)) : nil
        }
        .sorted { $0.1 > $1.1 }
        .prefix(limit)
        .map { (path: $0.0, cpu: $0.1) }
    }
}

// MARK: - Monitor

/// Samples the Mac every 2 seconds while a System widget is on screen.
@MainActor
final class SystemMonitor: ObservableObject {
    static let shared = SystemMonitor()

    @Published private(set) var snapshot = SystemSnapshot()

    private var timer: Timer?
    private var users = 0
    /// Only widgets that list the busiest apps pay for scanning every process.
    private var appUsers = 0
    private var lastTicks: (busy: UInt64, total: UInt64)?
    private var lastNet: (inBytes: UInt64, outBytes: UInt64, time: Date)?
    private var lastAppTimes: (times: [String: Double], time: Date)?
    private var names: [String: String] = [:]
    private let cores = ProcessInfo.processInfo.activeProcessorCount
    private let tickSeconds: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1e9
    }()

    func start(apps: Bool = false) {
        users += 1
        if apps { appUsers += 1 }
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
    }

    /// The last widget gone stops sampling, so a hidden widget costs nothing.
    func stop(apps: Bool = false) {
        users = max(0, users - 1)
        if apps { appUsers = max(0, appUsers - 1) }
        guard users == 0 else { return }
        timer?.invalidate()
        timer = nil
        lastTicks = nil
        lastNet = nil
        lastAppTimes = nil
    }

    private func sample() {
        var s = snapshot
        if let cpu = readCPU() {
            s.cpu = cpu
            s.cpuHistory = SystemSnapshot.appending(cpu, to: s.cpuHistory)
        }
        s.memoryUsed = readMemory() ?? s.memoryUsed
        s.pressure = readPressure()
        (s.diskFree, s.diskTotal) = readDisk()
        s.battery = readBattery()
        if let (down, up) = readNetwork() {
            (s.netIn, s.netOut) = (down, up)
            s.netHistory = SystemSnapshot.appending(down + up, to: s.netHistory)
        }
        if appUsers > 0 { s.topApps = readTopApps() } else { s.topApps = []; lastAppTimes = nil }
        let thermal = ProcessInfo.processInfo.thermalState
        s.hot = thermal == .serious || thermal == .critical
        snapshot = s
    }

    private func readCPU() -> Double? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0), system = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        let busy = user + system + nice, total = busy + idle
        defer { lastTicks = (busy, total) }
        guard let last = lastTicks, total > last.total else { return nil }
        return Double(busy - last.busy) / Double(total - last.total)
    }

    private func readMemory() -> UInt64? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = UInt64(getpagesize())
        // Activity Monitor's "Memory Used": app memory + wired + compressed.
        let app = UInt64(stats.internal_page_count) - min(UInt64(stats.purgeable_count), UInt64(stats.internal_page_count))
        return (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
    }

    private func readPressure() -> MemoryPressure {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
        return MemoryPressure(level: level)
    }

    private func readDisk() -> (Int64, Int64) {
        let values = try? URL(fileURLWithPath: "/").resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        return (values?.volumeAvailableCapacityForImportantUsage ?? 0, Int64(values?.volumeTotalCapacity ?? 0))
    }

    private func readBattery() -> BatteryState? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  let current = desc[kIOPSCurrentCapacityKey] as? Int,
                  let max = desc[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let charging = desc[kIOPSIsChargingKey] as? Bool ?? false
            let onPower = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            let minutes = desc[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int
            return BatteryState(percent: Int((Double(current) / Double(max) * 100).rounded()),
                                charging: charging, onPower: onPower,
                                minutesLeft: minutes.flatMap { $0 > 0 ? $0 : nil })
        }
        return nil
    }

    private func readNetwork() -> (Double, Double)? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var inBytes: UInt64 = 0, outBytes: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ptr = cursor {
            let entry = ptr.pointee
            let name = String(cString: entry.ifa_name)
            if entry.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), !name.hasPrefix("lo"),
               let data = entry.ifa_data?.assumingMemoryBound(to: if_data.self) {
                inBytes += UInt64(data.pointee.ifi_ibytes)
                outBytes += UInt64(data.pointee.ifi_obytes)
            }
            cursor = entry.ifa_next
        }
        let now = Date()
        defer { lastNet = (inBytes, outBytes, now) }
        guard let last = lastNet, inBytes >= last.inBytes, outBytes >= last.outBytes else { return nil }
        let dt = max(now.timeIntervalSince(last.time), 0.1)
        return (Double(inBytes - last.inBytes) / dt, Double(outBytes - last.outBytes) / dt)
    }

    /// CPU time of every process we may read, added up per app bundle (helpers included).
    private func readTopApps() -> [TopApp] {
        var pids = [pid_t](repeating: 0, count: 4096)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }
        var times: [String: Double] = [:]
        var pathBuffer = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(Int(count)) where pid > 0 {
            guard proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0,
                  let bundle = SystemFormat.appBundle(of: String(cString: pathBuffer)) else { continue }
            var usage = rusage_info_v2()
            let ok = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
                }
            }
            guard ok == 0 else { continue }
            times[bundle, default: 0] += Double(usage.ri_user_time + usage.ri_system_time) * tickSeconds
        }
        let now = Date()
        defer { lastAppTimes = (times, now) }
        guard let last = lastAppTimes else { return snapshot.topApps }
        return TopApps.rank(previous: last.times, current: times, interval: now.timeIntervalSince(last.time), cores: cores)
            .map { TopApp(path: $0.path, name: name(of: $0.path), cpu: $0.cpu) }
    }

    private func name(of path: String) -> String {
        if let known = names[path] { return known }
        let name = (FileManager.default.displayName(atPath: path) as NSString).deletingPathExtension
        names[path] = name
        return name
    }

    static func openActivityMonitor() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }
}

// MARK: - Views

struct SystemWidget: View {
    let widget: WidgetInstance
    @ObservedObject private var monitor = SystemMonitor.shared

    var body: some View {
        // Fixed for this view's life, so start and stop always pair up.
        let apps = widget.size.h >= 4
        SystemContent(snapshot: monitor.snapshot, size: widget.size, shows: .init(widget: widget))
            .onAppear { monitor.start(apps: apps) }
            .onDisappear { monitor.stop(apps: apps) }
            .id(apps)
    }
}

/// Which readings the widget shows (Edit Widget toggles).
struct SystemShows: Equatable {
    var cpu = true, memory = true, disk = true, battery = true, network = true, apps = true

    init() {}

    init(widget: WidgetInstance) {
        cpu = widget.bool("cpu", true)
        memory = widget.bool("memory", true)
        disk = widget.bool("disk", true)
        battery = widget.bool("battery", true)
        network = widget.bool("network", true)
        apps = widget.bool("apps", true)
    }
}

struct SystemContent: View {
    let snapshot: SystemSnapshot
    let size: WidgetSize
    var shows = SystemShows()
    @Environment(\.widgetTheme) private var theme

    private var isWide: Bool { size.w >= 4 }
    private var isTall: Bool { size.h >= 4 }

    var body: some View {
        Group {
            if !isWide && !isTall { rings }
            else if !isTall { medium }
            else { full }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { SystemMonitor.openActivityMonitor() }
        .help("Open Activity Monitor")
    }

    // MARK: Pieces

    private struct Reading: Identifiable {
        let id: String
        let value: Double
        let text: String
        let tint: Color
    }

    /// The ring readings the toggles allow, in a fixed order; network has no ring.
    private var readings: [Reading] {
        var list: [Reading] = []
        if shows.cpu { list.append(.init(id: "CPU", value: snapshot.cpu, text: SystemFormat.percent(snapshot.cpu), tint: .blue)) }
        if shows.memory {
            list.append(.init(id: "Memory", value: snapshot.memoryFraction, text: SystemFormat.percent(snapshot.memoryFraction),
                              tint: snapshot.pressure.color))
        }
        if shows.disk { list.append(.init(id: "Disk", value: snapshot.diskFraction, text: SystemFormat.percent(snapshot.diskFraction), tint: .orange)) }
        if shows.battery, let b = snapshot.battery {
            list.append(.init(id: "Battery", value: Double(b.percent) / 100, text: "\(b.percent)%", tint: batteryTint(b)))
        }
        return list
    }

    private func batteryTint(_ b: BatteryState) -> Color {
        b.charging || b.onPower ? .green : b.percent <= 20 ? .red : .green
    }

    /// Small: up to four rings in a 2×2 grid.
    private var rings: some View {
        let items = Array(readings.prefix(4))
        return VStack(spacing: 0) {
            if items.isEmpty, shows.network {
                networkBlock(graph: true)
            } else {
                // Rows of two, centered, so three rings don't lean left.
                VStack(spacing: 8) {
                    ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { start in
                        HStack(spacing: 14) {
                            ForEach(items[start..<min(start + 2, items.count)]) { ring($0) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func ring(_ r: Reading) -> some View {
        VStack(spacing: 3) {
            ZStack {
                Circle().stroke(r.tint.opacity(0.18), lineWidth: 5)
                Circle().trim(from: 0, to: min(max(r.value, 0.001), 1))
                    .stroke(r.tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.6), value: r.value)
                    .neonGlow(r.tint, radius: 4)
                Text(r.text).font(theme.hero(11, weight: .semibold))
                    .minimumScaleFactor(0.7).lineLimit(1)
            }
            .frame(width: 44, height: 44)
            Text(r.id).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
        }
    }

    /// Medium: CPU with its graph on the left, the other readings as bars on the right.
    private var medium: some View {
        HStack(alignment: .top, spacing: 16) {
            if shows.cpu {
                cpuBlock(graphHeight: nil).frame(maxWidth: .infinity)
            }
            VStack(alignment: .leading, spacing: 7) {
                bars(compact: true)
                if shows.network { Spacer(minLength: 0); networkLine }
                warnings
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// Tall and large: everything, then the busiest apps as far as room allows.
    private var full: some View {
        VStack(alignment: .leading, spacing: 10) {
            WidgetHeader(title: "System", systemImage: "gauge.with.dots.needle.33percent") {
                Image(systemName: "arrow.up.forward.app").font(.caption).foregroundStyle(.tertiary)
            }
            if shows.cpu { cpuBlock(graphHeight: isWide ? 46 : 34) }
            if isWide {
                Grid(horizontalSpacing: 16, verticalSpacing: 8) {
                    let list = barItems
                    ForEach(Array(stride(from: 0, to: list.count, by: 2)), id: \.self) { start in
                        GridRow {
                            ForEach(list[start..<min(start + 2, list.count)], id: \.title) { bar($0) }
                        }
                    }
                }
            } else {
                bars(compact: false)
            }
            if shows.network { networkBlock(graph: isWide) }
            warnings
            if shows.apps {
                topApps.frame(maxHeight: .infinity, alignment: .top)
            } else {
                Spacer(minLength: 0)
            }
        }
    }

    private func cpuBlock(graphHeight: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("CPU").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(SystemFormat.percent(snapshot.cpu)).font(theme.hero(graphHeight == nil ? 30 : 24, weight: .regular))
                    .neonGlow(.blue, radius: 4)
            }
            Sparkline(values: snapshot.cpuHistory, maxValue: 1, tint: .blue)
                .frame(height: graphHeight)
                .frame(maxHeight: graphHeight == nil ? .infinity : nil)
        }
    }

    private struct BarItem {
        let title: String
        let value: Double
        let detail: String
        let tint: Color
        /// What's shown when the full detail doesn't fit.
        var short: String? = nil
    }

    private var barItems: [BarItem] {
        var list: [BarItem] = []
        if shows.memory {
            list.append(.init(title: "Memory", value: snapshot.memoryFraction,
                              detail: SystemFormat.memory(used: snapshot.memoryUsed, total: snapshot.memoryTotal),
                              tint: snapshot.pressure.color))
        }
        if shows.disk {
            list.append(.init(title: "Disk", value: snapshot.diskFraction,
                              detail: "\(SystemFormat.bytes(snapshot.diskFree)) free", tint: .orange))
        }
        if shows.battery, let b = snapshot.battery {
            list.append(.init(title: b.charging ? "Battery ⚡︎" : "Battery", value: Double(b.percent) / 100,
                              detail: "\(b.percent)% · \(b.line)", tint: batteryTint(b), short: "\(b.percent)%"))
        }
        return list
    }

    private func bars(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 9) {
            ForEach(barItems, id: \.title) { bar($0) }
        }
    }

    private func bar(_ item: BarItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(item.title).font(.caption.weight(.semibold))
                Spacer(minLength: 4)
                ViewThatFits(in: .horizontal) {
                    Text(item.detail)
                    if let short = item.short { Text(short) }
                }
                .font(.caption2).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }
            Capsule().fill(item.tint.opacity(0.18)).frame(height: 5)
                .overlay(alignment: .leading) {
                    GeometryReader { geo in
                        Capsule().fill(item.tint).frame(width: max(5, geo.size.width * min(max(item.value, 0), 1)))
                            .animation(.easeOut(duration: 0.6), value: item.value)
                    }
                }
        }
    }

    private var networkLine: some View {
        HStack(spacing: 8) {
            Label(SystemFormat.rate(snapshot.netIn), systemImage: "arrow.down").foregroundStyle(.secondary)
            Label(SystemFormat.rate(snapshot.netOut), systemImage: "arrow.up").foregroundStyle(.secondary)
        }
        .font(.caption2).monospacedDigit().labelStyle(TightLabel()).lineLimit(1)
    }

    private func networkBlock(graph: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Network").font(.caption.weight(.semibold))
                    Spacer(minLength: 4)
                    networkLine
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Network").font(.caption.weight(.semibold))
                    networkLine
                }
            }
            if graph {
                Sparkline(values: snapshot.netHistory, maxValue: nil, tint: .teal).frame(height: 24)
            }
        }
    }

    @ViewBuilder private var warnings: some View {
        if snapshot.hot {
            Label("Your Mac is hot and may slow down", systemImage: "thermometer.high")
                .font(.caption2).foregroundStyle(.orange).lineLimit(1)
        }
        if let pressure = snapshot.pressure.label, shows.memory {
            Label(pressure, systemImage: "memorychip")
                .font(.caption2).foregroundStyle(snapshot.pressure.color).lineLimit(1)
        }
    }

    /// The busiest apps, as many as fit the room left.
    @ViewBuilder private var topApps: some View {
        if snapshot.topApps.isEmpty {
            Label("Nothing busy right now", systemImage: "leaf")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            ViewThatFits(in: .vertical) {
                ForEach((1...snapshot.topApps.count).reversed(), id: \.self) { count in
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Busiest apps").font(.caption2.weight(.bold)).foregroundStyle(.secondary).textCase(.uppercase)
                        ForEach(snapshot.topApps.prefix(count)) { app in
                            HStack(spacing: 6) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                                    .resizable().frame(width: 16, height: 16)
                                Text(app.name).font(.caption).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(SystemFormat.share(app.cpu)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                EmptyView()
            }
        }
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) { configuration.icon; configuration.title }
    }
}

/// A filled line graph of recent values. `maxValue` nil scales to the largest value.
struct Sparkline: View {
    let values: [Double]
    let maxValue: Double?
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let top = max(maxValue ?? (values.max() ?? 1), 0.0001)
            let count = SystemSnapshot.historyLength
            let step = geo.size.width / CGFloat(max(count - 1, 1))
            // Newest on the right; a short history starts part way across.
            let points = values.enumerated().map { index, value in
                CGPoint(x: CGFloat(count - values.count + index) * step,
                        y: geo.size.height * (1 - CGFloat(min(max(value / top, 0), 1))))
            }
            ZStack {
                if let first = points.first, let last = points.last {
                    Path { p in
                        p.move(to: CGPoint(x: first.x, y: geo.size.height))
                        points.forEach { p.addLine(to: $0) }
                        p.addLine(to: CGPoint(x: last.x, y: geo.size.height))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [tint.opacity(0.35), tint.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                    Path { p in p.addLines(points) }
                        .stroke(tint, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                }
            }
        }
        .background(alignment: .bottom) { Rectangle().fill(.secondary.opacity(0.2)).frame(height: 0.5) }
    }
}

extension SystemSnapshot {
    /// A believable Mac for snapshots.
    static func sample(battery: Bool = true, pressure: MemoryPressure = .normal) -> SystemSnapshot {
        let cpu: [Double] = (0..<SystemSnapshot.historyLength).map { (i: Int) -> Double in
            let wave: Double = 0.1 * sin(Double(i) / 5)
            let spike: Double = i % 9 == 0 ? 0.12 : 0
            return 0.12 + wave + spike
        }
        let net: [Double] = (0..<SystemSnapshot.historyLength).map { (i: Int) -> Double in
            200_000 + 900_000 * max(0, sin(Double(i) / 4))
        }
        return SystemSnapshot(
            cpu: cpu.last ?? 0.2, cpuHistory: cpu,
            memoryUsed: 11_200_000_000, memoryTotal: 17_179_869_184, pressure: pressure,
            diskFree: 182_000_000_000, diskTotal: 494_000_000_000,
            battery: battery ? BatteryState(percent: 76, charging: false, onPower: false, minutesLeft: 245) : nil,
            netIn: 1_240_000, netOut: 86_000, netHistory: net,
            topApps: [
                TopApp(path: "/Applications/Google Chrome.app", name: "Google Chrome", cpu: 0.084),
                TopApp(path: "/Applications/Visual Studio Code.app", name: "Visual Studio Code", cpu: 0.041),
                TopApp(path: "/Applications/Spotify.app", name: "Spotify", cpu: 0.017),
                TopApp(path: "/System/Applications/Mail.app", name: "Mail", cpu: 0.006),
            ])
    }
}
