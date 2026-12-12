import AppKit
import SwiftUI

// MARK: - Weather

/// Apple's Weather widget: a sky for the weather and the hour, the place, a big
/// thin temperature, the condition and the day's high and low; hours and days
/// when there's room.
struct WeatherNative: View {
    let report: WeatherReport
    let size: WidgetSize
    var now = Date()
    /// Set while this is only the time zone's city: the way to the real place.
    var useLocation: (() -> Void)? = nil

    private var condition: (symbol: String, text: String) { WeatherCode.describe(report.code, isDay: report.isDay) }
    private func deg(_ v: Double) -> String { "\(Int(v.rounded()))°" }

    var body: some View {
        Group {
            if size.w >= 4 && size.h >= 4 { large } else if size.w >= 4 { medium } else if size.h >= 4 { tall } else { small }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
        .widgetBackdrop(.gradient("sky-\(Self.sky(report.code, isDay: report.isDay))", Self.skyColors(report.code, isDay: report.isDay)))
    }

    // 2×2
    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            place
            Text(deg(report.temperature)).font(.system(size: 46, weight: .light)).padding(.top, -2)
            Spacer(minLength: 0)
            summary
        }
    }

    // 2×4
    private var tall: some View {
        VStack(alignment: .leading, spacing: 0) {
            small.frame(height: 128)
            Divider().overlay(.white.opacity(0.35)).padding(.vertical, 8)
            days(4, compact: true)
            Spacer(minLength: 0)
        }
    }

    // 4×2
    private var medium: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            Spacer(minLength: 6)
            hours
        }
    }

    // 4×4
    private var large: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            Spacer(minLength: 8)
            hours
            Divider().overlay(.white.opacity(0.35)).padding(.vertical, 10)
            days(5, compact: false)
            Spacer(minLength: 0)
        }
    }

    private var top: some View {
        VStack(alignment: .leading, spacing: 0) {
            place
            HStack(alignment: .top) {
                Text(deg(report.temperature)).font(.system(size: 40, weight: .light))
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Image(systemName: condition.symbol).symbolRenderingMode(.multicolor).font(.system(size: 15))
                    Text(condition.text).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if let t = report.today { Text("H:\(deg(t.high)) L:\(deg(t.low))").font(.system(size: 12, weight: .semibold)) }
                }
                .padding(.top, 4)
            }
        }
    }

    private var place: some View {
        HStack(spacing: 4) {
            Text(report.place).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            if report.isCurrentLocation { Image(systemName: "location.fill").font(.system(size: 9)) }
            if let useLocation {
                ViewThatFits(in: .horizontal) {
                    locationButton("Use My Location", useLocation)
                    locationButton(nil, useLocation)
                }
            }
            Spacer(minLength: 2)
            AppLogo(brand: .weather, size: 18)
        }
    }

    private func locationButton(_ title: String?, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: "location.slash.fill").font(.system(size: 9, weight: .bold))
                if let title { Text(title).font(.system(size: 11, weight: .semibold)).fixedSize() }
            }
            .padding(.horizontal, 7).frame(height: 18)
            .background(.white.opacity(0.22), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("This is your time zone's city. Click to use your location.")
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 2) {
            Image(systemName: condition.symbol).symbolRenderingMode(.multicolor).font(.system(size: 15))
            Text(condition.text).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            if let t = report.today { Text("H:\(deg(t.high)) L:\(deg(t.low))").font(.system(size: 12, weight: .semibold)) }
        }
    }

    private var hours: some View {
        let upcoming = Array(report.hours.filter { $0.date > now.addingTimeInterval(-3600) }.prefix(6))
        return HStack(spacing: 0) {
            ForEach(Array(upcoming.enumerated()), id: \.offset) { i, h in
                VStack(spacing: 4) {
                    Text(i == 0 ? "Now" : h.date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted))))
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                    Image(systemName: WeatherCode.describe(h.code, isDay: h.isDay).symbol)
                        .symbolRenderingMode(.multicolor).font(.system(size: 15)).frame(height: 18)
                    Text(deg(h.temperature)).font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func days(_ count: Int, compact: Bool) -> some View {
        let list = Array(report.days.prefix(count))
        let lo = list.map(\.low).min() ?? 0, hi = list.map(\.high).max() ?? 1
        return VStack(spacing: compact ? 7 : 9) {
            ForEach(Array(list.enumerated()), id: \.offset) { i, d in
                HStack(spacing: 8) {
                    Text(i == 0 ? "Today" : d.date.formatted(.dateTime.weekday(.abbreviated)))
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1).frame(width: compact ? 40 : 52, alignment: .leading)
                    Image(systemName: WeatherCode.describe(d.code).symbol).symbolRenderingMode(.multicolor)
                        .font(.system(size: 14)).frame(width: compact ? 18 : 22)
                    if compact {
                        Spacer(minLength: 0)
                        Text(deg(d.low)).foregroundStyle(.white.opacity(0.6)).fixedSize()
                        Text(deg(d.high)).fixedSize()
                    } else {
                        Text(deg(d.low)).foregroundStyle(.white.opacity(0.6)).frame(width: 30, alignment: .trailing)
                        DayRange(low: d.low, high: d.high, min: lo, max: hi).frame(height: 4)
                        Text(deg(d.high)).frame(width: 30, alignment: .leading)
                    }
                }
                .font(.system(size: 13, weight: .semibold))
            }
        }
    }

    enum Sky: String { case clear, cloudy, rain, storm, snow, fog }

    static func sky(_ code: Int, isDay: Bool) -> String { kind(code).rawValue + (isDay ? "-day" : "-night") }

    static func kind(_ code: Int) -> Sky {
        switch code {
        case 0, 1: .clear
        case 2, 3: .cloudy
        case 45, 48: .fog
        case 71...77, 85, 86: .snow
        case 95...99: .storm
        case 51...67, 80...82: .rain
        default: .cloudy
        }
    }

    /// Top to bottom, like the Weather app's skies.
    static func skyColors(_ code: Int, isDay: Bool) -> [Color] {
        let hex: [String] = switch (kind(code), isDay) {
        case (.clear, true): ["#2B6FCB", "#64A7EB"]
        case (.clear, false): ["#0B1532", "#2B3A68"]
        case (.cloudy, true): ["#557092", "#8BA2BD"]
        case (.cloudy, false): ["#1B2230", "#3A4556"]
        case (.fog, true): ["#76838F", "#A6B0B9"]
        case (.fog, false): ["#2A3038", "#48505B"]
        case (.rain, true): ["#44566B", "#6B7E92"]
        case (.rain, false): ["#151C26", "#33404F"]
        case (.storm, _): ["#232832", "#454C5A"]
        case (.snow, true): ["#7488A2", "#AEBBCC"]
        case (.snow, false): ["#2A3443", "#4E5A6B"]
        }
        return hex.compactMap { Color(hex: $0) }
    }
}

/// The week's temperature range, with this day's part filled in.
private struct DayRange: View {
    let low: Double, high: Double, min: Double, max: Double

    var body: some View {
        GeometryReader { geo in
            let span = Swift.max(max - min, 1)
            let x0 = (low - min) / span * geo.size.width, x1 = (high - min) / span * geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.18))
                Capsule().fill(LinearGradient(colors: [Color(hex: "#8FD3F4")!, Color(hex: "#F7D44C")!, Color(hex: "#F39A3D")!],
                                              startPoint: .leading, endPoint: .trailing))
                    .frame(width: Swift.max(x1 - x0, 4)).offset(x: x0)
            }
        }
    }
}

// MARK: - Reminders

/// Apple's Reminders widget: the app's icon, the list's name and a big count in
/// the list's color, then reminders with hollow circles you can tick.
struct RemindersNative: View {
    let reminders: [ReminderRow]
    let size: WidgetSize
    var completing: Set<String> = []
    var now = Date()
    var complete: (String) -> Void = { _ in }
    @Environment(\.widgetTheme) private var theme

    private var accent: Color { Color(hex: "#FF9500")! }  // Reminders' "Today"-style orange

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                AppLogo(brand: .reminders, size: 26)
                Spacer()
                Text("\(reminders.count)").font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(accent)
            }
            Text("Reminders").font(.system(size: 14, weight: .bold)).foregroundStyle(accent)
            if reminders.isEmpty {
                Spacer(minLength: 0)
                Text("All done").font(.system(size: 13, weight: .medium)).foregroundStyle(theme.m3.onSurfaceVariant)
                Spacer(minLength: 0)
            } else {
                GeometryReader { geo in
                    let columns = GridFill.columns(width: geo.size.width, minItem: 170)
                    GoogleScroll {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .topLeading), count: columns),
                                  alignment: .leading, spacing: 8) {
                            ForEach(reminders) { row($0) }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.reminders") {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            }
        }
    }

    private func row(_ r: ReminderRow) -> some View {
        let done = completing.contains(r.id)
        let overdue = (r.due ?? .distantFuture) < now
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { complete(r.id) } label: {
                ZStack {
                    Circle().strokeBorder(done ? r.color : theme.m3.onSurfaceVariant.opacity(0.6), lineWidth: 1.5)
                    if done { Circle().fill(r.color).padding(3) }
                }
                .frame(width: 16, height: 16)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                Text(r.title).font(.system(size: 13)).foregroundStyle(theme.m3.onSurface).lineLimit(1)
                if let due = r.due {
                    Text(Self.when(due, hasTime: r.hasTime, now: now)).font(.system(size: 11))
                        .foregroundStyle(overdue ? Color.red : theme.m3.onSurfaceVariant)
                }
            }
        }
        .opacity(done ? 0.5 : 1)
    }

    static func when(_ date: Date, hasTime: Bool, now: Date) -> String {
        let cal = Calendar.current
        let time = hasTime ? ", " + date.formatted(date: .omitted, time: .shortened) : ""
        if cal.isDate(date, inSameDayAs: now) { return "Today" + time }
        if let t = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(date, inSameDayAs: t) { return "Tomorrow" + time }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(date, inSameDayAs: y) { return "Yesterday" + time }
        return date.formatted(.dateTime.day().month(.abbreviated)) + time
    }
}
