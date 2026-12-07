import SwiftUI
import Darwin
import IOKit.ps

/// Samples CPU, memory, disk, battery and network every 2 seconds.
@MainActor
final class SystemMonitor: ObservableObject {
    static let shared = SystemMonitor()

    @Published private(set) var cpu: Double = 0
    @Published private(set) var memoryUsed: UInt64 = 0
    let memoryTotal = ProcessInfo.processInfo.physicalMemory
    @Published private(set) var diskFree: Int64 = 0
    @Published private(set) var diskTotal: Int64 = 0
    @Published private(set) var battery: Int?
    @Published private(set) var charging = false
    @Published private(set) var netIn: Double = 0
    @Published private(set) var netOut: Double = 0

    private var timer: Timer?
    private var lastTicks: (busy: UInt64, total: UInt64)?
    private var lastNet: (inBytes: UInt64, outBytes: UInt64, time: Date)?

    func start() {
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
    }

    private func sample() {
        sampleCPU()
        sampleMemory()
        sampleDisk()
        sampleBattery()
        sampleNetwork()
    }

    private func sampleCPU() {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let user = UInt64(info.cpu_ticks.0), system = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        let busy = user + system + nice, total = busy + idle
        if let last = lastTicks, total > last.total {
            cpu = Double(busy - last.busy) / Double(total - last.total)
        }
        lastTicks = (busy, total)
    }

    private func sampleMemory() {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let page = UInt64(getpagesize())
        memoryUsed = (UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
    }

    private func sampleDisk() {
        let values = try? URL(fileURLWithPath: "/").resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        diskFree = values?.volumeAvailableCapacityForImportantUsage ?? 0
        diskTotal = Int64(values?.volumeTotalCapacity ?? 0)
    }

    private func sampleBattery() {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            battery = nil
            return
        }
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  let current = desc["Current Capacity"] as? Int,
                  let max = desc["Max Capacity"] as? Int, max > 0 else { continue }
            battery = Int((Double(current) / Double(max) * 100).rounded())
            charging = desc["Is Charging"] as? Bool ?? false
            return
        }
        battery = nil
    }

    private func sampleNetwork() {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return }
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
        if let last = lastNet, inBytes >= last.inBytes, outBytes >= last.outBytes {
            let dt = max(now.timeIntervalSince(last.time), 0.1)
            netIn = Double(inBytes - last.inBytes) / dt
            netOut = Double(outBytes - last.outBytes) / dt
        }
        lastNet = (inBytes, outBytes, now)
    }
}

struct SystemWidget: View {
    let widget: WidgetInstance
    @ObservedObject private var monitor = SystemMonitor.shared

    var body: some View {
        Group {
            if widget.size.w >= 4 || widget.size.h >= 4 { list } else { gauges }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { monitor.start() }
    }

    private var memoryFraction: Double { Double(monitor.memoryUsed) / Double(max(monitor.memoryTotal, 1)) }
    private var diskFraction: Double {
        monitor.diskTotal > 0 ? 1 - Double(monitor.diskFree) / Double(monitor.diskTotal) : 0
    }

    /// Small size: one CPU ring plus a few one-line readings.
    private var gauges: some View {
        VStack(alignment: .leading, spacing: 8) {
            Gauge(value: min(max(monitor.cpu, 0), 1)) { EmptyView() } currentValueLabel: {
                Image(systemName: "cpu").font(.caption)
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(.accentColor)
            .scaleEffect(0.85, anchor: .topLeading)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 2) {
                if widget.bool("cpu", true) { Text("CPU \(Int(monitor.cpu * 100))%") }
                if widget.bool("memory", true) { Text("RAM \(Int(memoryFraction * 100))%") }
                if widget.bool("disk", true) { Text("SSD \(Int(diskFraction * 100))%") }
                if widget.bool("battery", true), let b = monitor.battery { Text("BAT \(b)%\(monitor.charging ? " ⚡︎" : "")") }
            }
            .font(.caption.weight(.medium))
            .monospacedDigit()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func ring(_ value: Double, _ label: String, _ tint: Color) -> some View {
        Gauge(value: min(max(value, 0), 1)) { Text(label) } currentValueLabel: {
            Text("\(Int(value * 100))").font(.caption.weight(.semibold))
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .tint(tint)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 10) {
            WidgetHeader(title: "System", systemImage: "gauge.with.dots.needle.33percent")
            if widget.bool("cpu", true) {
                bar("CPU", value: monitor.cpu, detail: "\(Int(monitor.cpu * 100))%", tint: .blue)
            }
            if widget.bool("memory", true) {
                bar("Memory", value: memoryFraction,
                    detail: "\(bytes(Int64(monitor.memoryUsed))) of \(bytes(Int64(monitor.memoryTotal)))", tint: .purple)
            }
            if widget.bool("disk", true) {
                bar("Disk", value: diskFraction, detail: "\(bytes(monitor.diskFree)) free", tint: .orange)
            }
            if widget.bool("battery", true), let b = monitor.battery {
                bar(monitor.charging ? "Battery ⚡︎" : "Battery", value: Double(b) / 100, detail: "\(b)%", tint: .green)
            }
            if widget.bool("network", true) {
                HStack {
                    Text("Network").font(.caption.weight(.semibold))
                    Spacer()
                    Label(bytes(Int64(monitor.netIn)) + "/s", systemImage: "arrow.down")
                    Label(bytes(Int64(monitor.netOut)) + "/s", systemImage: "arrow.up")
                }
                .font(.caption).monospacedDigit()
            }
        }
    }

    private func bar(_ title: String, value: Double, detail: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.caption.weight(.semibold))
                Spacer()
                Text(detail).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            ProgressView(value: min(max(value, 0), 1)).tint(tint)
        }
    }

    private func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .memory)
    }
}
