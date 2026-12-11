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
    @Environment(\.nativeLook) private var native

    var body: some View {
        // Fixed for this view's life, so start and stop always pair up.
        let apps = widget.size.design.h >= 4
        Group {
            if native {
                SystemNative(snapshot: monitor.snapshot, size: widget.size.design, shows: .init(widget: widget))
            } else {
                SystemContent(snapshot: monitor.snapshot, size: widget.size.design, shows: .init(widget: widget))
            }
        }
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
    @Environment(\.cardHasBand) private var hasBand

    private var isWide: Bool { size.w >= 4 }
    private var isTall: Bool { size.h >= 4 }
    private var m3: MaterialScheme { theme.m3 }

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

    // MARK: Colors

    /// Red for trouble only; otherwise each reading keeps its own tonal family.
    private var alert: Color { m3.isDark ? Color(red: 1, green: 0.55, blue: 0.5) : Color(red: 0.73, green: 0.1, blue: 0.1) }

    private func tint(_ id: String) -> Color {
        switch id {
        case "CPU": m3.primary
        case "Memory": snapshot.pressure == .normal ? m3.tertiary : alert
        case "Disk": m3.secondary
        default:
            if let b = snapshot.battery, !b.charging, !b.onPower, b.percent <= 20 { alert } else { m3.primary }
        }
    }

    // MARK: Pieces

    private struct Reading: Identifiable {
        let id: String
        let value: Double
        let text: String
        let symbol: String
    }

    /// The ring readings the toggles allow, in a fixed order; network has no ring.
    private var readings: [Reading] {
        var list: [Reading] = []
        if shows.cpu { list.append(.init(id: "CPU", value: snapshot.cpu, text: SystemFormat.percent(snapshot.cpu), symbol: "cpu")) }
        if shows.memory {
            list.append(.init(id: "Memory", value: snapshot.memoryFraction, text: SystemFormat.percent(snapshot.memoryFraction),
                              symbol: "memorychip"))
        }
        if shows.disk { list.append(.init(id: "Disk", value: snapshot.diskFraction, text: SystemFormat.percent(snapshot.diskFraction), symbol: "internaldrive")) }
        if shows.battery, let b = snapshot.battery {
            list.append(.init(id: "Battery", value: Double(b.percent) / 100, text: "\(b.percent)%",
                              symbol: b.charging ? "bolt.fill" : "battery.75"))
        }
        return list
    }

    /// Small: up to four wavy rings, each on its own tile of a connected grid.
    private var rings: some View {
        // Under a card band a small widget has room for one row of rings.
        let items = Array(readings.prefix(hasBand && size.h <= 2 ? 2 : 4))
        return Group {
            if items.isEmpty, shows.network {
                networkBlock(graph: true)
            } else {
                Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                    ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { start in
                        GridRow {
                            ForEach(Array(items[start..<min(start + 2, items.count)].enumerated()), id: \.element.id) { offset, r in
                                ring(r)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(UnevenRoundedRectangle(cornerRadii: .grid(start + offset, count: items.count), style: .continuous)
                                        .fill(m3.surfaceContainerHighest))
                                    .gridCellColumns(items.count % 2 == 1 && start + offset == items.count - 1 ? 2 : 1)
                            }
                        }
                    }
                }
            }
        }
    }

    private func ring(_ r: Reading) -> some View {
        VStack(spacing: 2) {
            ZStack {
                M3WavyRing(progress: r.value, lineWidth: 6, color: tint(r.id), wavy: false, track: m3.surfaceContainer)
                    .animation(.easeOut(duration: 0.6), value: r.value)
                Text(r.text).font(theme.type.label(11, .bold)).foregroundStyle(m3.onSurface)
                    .minimumScaleFactor(0.7).lineLimit(1).padding(.horizontal, 6)
            }
            .frame(width: 46, height: 46)
            Text(r.id).font(theme.type.label(9, .bold)).foregroundStyle(m3.onSurfaceVariant).textCase(.uppercase)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    /// Medium: CPU with its graph on a tile at the left, the other readings as connected rows.
    private var medium: some View {
        HStack(alignment: .top, spacing: 8) {
            if shows.cpu {
                cpuBlock(graphHeight: nil).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            VStack(alignment: .leading, spacing: 6) {
                barRows(compact: true)
                Spacer(minLength: 0)
                // Three rows fill the height; the network line only comes with fewer.
                if shows.network && barItems.count < 3 { networkLine.padding(.leading, 4) }
                warnings
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// Tall and large: everything, then the busiest apps as far as room allows.
    private var full: some View {
        VStack(alignment: .leading, spacing: 8) {
            M3Header(title: "System", symbol: "gauge.with.dots.needle.33percent") {
                // Wide: the network rides in the header, leaving the room below to the apps.
                if isWide && shows.network { networkLine }
                else {
                    Image(systemName: "arrow.up.forward").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(m3.onSurfaceVariant)
                }
            }
            if shows.cpu { cpuBlock(graphHeight: isWide ? 34 : 24) }
            if isWide { barTiles } else { barRows(compact: true) }
            warnings
            // What's left goes to the network and the busiest apps, as much as fits.
            let network = shows.network && !isWide
            ViewThatFits(in: .vertical) {
                if shows.apps {
                    ForEach((1...max(1, snapshot.topApps.count)).reversed(), id: \.self) { limit in
                        VStack(alignment: .leading, spacing: 8) {
                            if network { networkBlock(graph: false) }
                            appList(limit: limit)
                        }
                    }
                }
                if network { networkBlock(graph: false) }
                EmptyView()
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .layoutPriority(-1)  // gets what the rest leaves, not an even share
        }
    }

    /// Wide sizes: memory, disk and battery side by side as tiles of one strip.
    private var barTiles: some View {
        let items = barItems
        return HStack(spacing: 3) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.title).font(theme.type.label(12, .semibold)).foregroundStyle(m3.onSurface).lineLimit(1)
                        Spacer(minLength: 2)
                        Text(item.short ?? item.detail).font(theme.type.label(12, .bold)).monospacedDigit()
                            .foregroundStyle(tint(item.id))
                    }
                    M3WavyBar(progress: item.value, height: 6, wavy: false, color: tint(item.id), track: m3.surfaceContainer)
                    Text(item.detail).font(theme.type.body(10, .medium)).foregroundStyle(m3.onSurfaceVariant).lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(UnevenRoundedRectangle(cornerRadii: .connected(first: i == 0, last: i == items.count - 1).sideways,
                                                   style: .continuous).fill(m3.surfaceContainerHighest))
            }
        }
    }

    private func cpuBlock(graphHeight: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("CPU").font(theme.type.label(12, .bold)).foregroundStyle(m3.onPrimaryContainer)
                Spacer(minLength: 0)
                Text(SystemFormat.percent(snapshot.cpu))
                    .font(theme.type.display(graphHeight == nil ? 34 : 26, .bold))
                    .foregroundStyle(m3.onPrimaryContainer)
                    .contentTransition(.numericText())
            }
            Sparkline(values: snapshot.cpuHistory, maxValue: 1, tint: m3.primary)
                .frame(height: graphHeight)
                .frame(maxHeight: graphHeight == nil ? .infinity : nil)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(m3.primaryContainer))
    }

    private struct BarItem {
        let id: String
        let title: String
        let value: Double
        let detail: String
        /// What's shown when the full detail doesn't fit.
        var short: String? = nil
    }

    private var barItems: [BarItem] {
        var list: [BarItem] = []
        if shows.memory {
            list.append(.init(id: "Memory", title: "Memory", value: snapshot.memoryFraction,
                              detail: SystemFormat.memory(used: snapshot.memoryUsed, total: snapshot.memoryTotal),
                              short: SystemFormat.percent(snapshot.memoryFraction)))
        }
        if shows.disk {
            list.append(.init(id: "Disk", title: "Disk", value: snapshot.diskFraction,
                              detail: "\(SystemFormat.bytes(snapshot.diskFree)) free", short: SystemFormat.percent(snapshot.diskFraction)))
        }
        if shows.battery, let b = snapshot.battery {
            list.append(.init(id: "Battery", title: b.charging ? "Battery ⚡︎" : "Battery", value: Double(b.percent) / 100,
                              detail: "\(b.percent)% · \(b.line)", short: "\(b.percent)%"))
        }
        return list
    }

    /// As many rows as fit the height, from the top.
    private func barRows(compact: Bool) -> some View {
        let all = barItems
        return ViewThatFits(in: .vertical) {
            ForEach((1...max(1, all.count)).reversed(), id: \.self) { n in
                let items = Array(all.prefix(n))
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                        bar(item, compact: compact).m3Row(first: i == 0, last: i == items.count - 1)
                    }
                }
            }
        }
    }

    private func bar(_ item: BarItem, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            HStack(spacing: 4) {
                Text(item.title).font(theme.type.label(12, .semibold)).foregroundStyle(m3.onSurface)
                Spacer(minLength: 4)
                ViewThatFits(in: .horizontal) {
                    Text(item.detail)
                    if let short = item.short { Text(short) }
                }
                .font(theme.type.body(11, .medium)).monospacedDigit().foregroundStyle(m3.onSurfaceVariant).lineLimit(1)
            }
            M3WavyBar(progress: item.value, height: compact ? 6 : 8, wavy: false, color: tint(item.id), track: m3.surfaceContainer)
                .animation(.easeOut(duration: 0.6), value: item.value)
        }
    }

    private var networkLine: some View {
        HStack(spacing: 8) {
            Label(SystemFormat.rate(snapshot.netIn), systemImage: "arrow.down")
            Label(SystemFormat.rate(snapshot.netOut), systemImage: "arrow.up")
        }
        .foregroundStyle(m3.onSurfaceVariant)
        .font(theme.type.body(11, .medium)).monospacedDigit().labelStyle(TightLabel()).lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private func networkBlock(graph: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Network").font(theme.type.label(12, .semibold)).foregroundStyle(m3.onSurface)
                    Spacer(minLength: 4)
                    networkLine
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Network").font(theme.type.label(12, .semibold)).foregroundStyle(m3.onSurface)
                    networkLine
                }
            }
            if graph {
                Sparkline(values: snapshot.netHistory, maxValue: nil, tint: m3.tertiary).frame(height: 24)
            }
        }
        .m3Row(first: true, last: true)
    }

    @ViewBuilder private var warnings: some View {
        if snapshot.hot {
            M3Chip(text: "Your Mac is hot and may slow down", symbol: "thermometer.high", tonal: true)
        }
        if let pressure = snapshot.pressure.label, shows.memory {
            M3Chip(text: pressure, symbol: "memorychip", tonal: true)
        }
    }

    /// The busiest apps, up to `limit`.
    @ViewBuilder private func appList(limit: Int) -> some View {
        if snapshot.topApps.isEmpty {
            Label("Nothing busy right now", systemImage: "leaf.fill")
                .font(theme.type.label(12, .medium)).foregroundStyle(m3.onSurfaceVariant).padding(.leading, 4)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("Busiest apps").font(theme.type.label(11, .bold)).foregroundStyle(m3.primary)
                    .padding(.leading, 4).padding(.bottom, 4)
                let apps = Array(snapshot.topApps.prefix(limit))
                ForEach(Array(apps.enumerated()), id: \.element.id) { i, app in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                            .resizable().frame(width: 18, height: 18)
                        Text(app.name).font(theme.type.label(12, .medium)).foregroundStyle(m3.onSurface).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(SystemFormat.share(app.cpu)).font(theme.type.label(11, .bold)).monospacedDigit()
                            .foregroundStyle(m3.onSecondaryContainer)
                            .padding(.horizontal, 7).padding(.vertical, 1)
                            .background(Capsule().fill(m3.secondaryContainer))
                    }
                    .m3Row(first: i == 0, last: i == apps.count - 1)
                }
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
                        .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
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
