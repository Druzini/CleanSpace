import SwiftUI

// MARK: - Time zones (pure, unit-tested)

enum ClockZone {
    /// Cities offered in Edit Widget, west to east.
    static let cities: [(name: String, id: String)] = [
        ("Honolulu", "Pacific/Honolulu"), ("Los Angeles", "America/Los_Angeles"), ("Denver", "America/Denver"),
        ("Chicago", "America/Chicago"), ("New York", "America/New_York"), ("Toronto", "America/Toronto"),
        ("Mexico City", "America/Mexico_City"), ("São Paulo", "America/Sao_Paulo"), ("Buenos Aires", "America/Argentina/Buenos_Aires"),
        ("Reykjavík", "Atlantic/Reykjavik"), ("London", "Europe/London"), ("Lisbon", "Europe/Lisbon"),
        ("Paris", "Europe/Paris"), ("Berlin", "Europe/Berlin"), ("Madrid", "Europe/Madrid"), ("Rome", "Europe/Rome"),
        ("Amsterdam", "Europe/Amsterdam"), ("Athens", "Europe/Athens"), ("Cairo", "Africa/Cairo"),
        ("Jerusalem", "Asia/Jerusalem"), ("Istanbul", "Europe/Istanbul"), ("Moscow", "Europe/Moscow"),
        ("Dubai", "Asia/Dubai"), ("Mumbai", "Asia/Kolkata"), ("Bangkok", "Asia/Bangkok"), ("Singapore", "Asia/Singapore"),
        ("Hong Kong", "Asia/Hong_Kong"), ("Shanghai", "Asia/Shanghai"), ("Seoul", "Asia/Seoul"), ("Tokyo", "Asia/Tokyo"),
        ("Sydney", "Australia/Sydney"), ("Auckland", "Pacific/Auckland"),
    ]

    /// The zone for a stored identifier; anything unknown means "here".
    static func zone(_ id: String) -> TimeZone { TimeZone(identifier: id) ?? .current }

    /// A readable name: the label if set, else the city, else nil for local time.
    static func title(id: String, label: String) -> String? {
        if !label.isEmpty { return label }
        guard !id.isEmpty, TimeZone(identifier: id) != nil, id != TimeZone.current.identifier else { return nil }
        if let city = cities.first(where: { $0.id == id }) { return city.name }
        return id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") }
    }

    /// "+7h", "−1h 30m", or "Same time" against the Mac's own zone.
    static func offset(of zone: TimeZone, at date: Date, from here: TimeZone = .current) -> String {
        let minutes = (zone.secondsFromGMT(for: date) - here.secondsFromGMT(for: date)) / 60
        if minutes == 0 { return "Same time" }
        let sign = minutes > 0 ? "+" : "−"
        let h = abs(minutes) / 60, m = abs(minutes) % 60
        return sign + (m == 0 ? "\(h)h" : "\(h)h \(m)m")
    }

    /// Angles for the hands, in degrees clockwise from 12.
    static func hands(_ date: Date, in zone: TimeZone) -> (hour: Double, minute: Double, second: Double) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let c = cal.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        let s = Double(c.second ?? 0) + Double(c.nanosecond ?? 0) / 1e9
        let m = Double(c.minute ?? 0) + s / 60
        let h = Double((c.hour ?? 0) % 12) + m / 60
        return (h * 30, m * 6, s * 6)
    }
}

// MARK: - Widget

struct ClockWidget: View {
    let widget: WidgetInstance

    var body: some View {
        let seconds = widget.bool("seconds", false)
        TimelineView(.periodic(from: .now, by: seconds ? 1 : 10)) { context in
            ClockContent(date: context.date, size: widget.size,
                         face: widget.string("face", "digital") == "analog" ? .analog : .digital,
                         zone: ClockZone.zone(widget.string("timezone")),
                         title: ClockZone.title(id: widget.string("timezone"), label: widget.string("label")),
                         use24h: widget.bool("24h", true), seconds: seconds,
                         greeting: widget.bool("greeting", true))
        }
    }

    static func greeting(hour: Int) -> String {
        switch hour {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        case 17..<22: "Good evening"
        default: "Good night"
        }
    }
}

struct ClockContent: View {
    enum Face { case digital, analog }

    let date: Date
    let size: WidgetSize
    var face: Face = .digital
    var zone: TimeZone = .current
    var title: String?
    var use24h = true
    var seconds = false
    var greeting = true
    @Environment(\.widgetTheme) private var theme

    private var isWide: Bool { size.w >= 4 }

    var body: some View {
        Group {
            switch (face, isWide) {
            case (.analog, false): AnalogDial(date: date, zone: zone, seconds: seconds).padding(2)
            case (.analog, true):
                HStack(spacing: 16) {
                    AnalogDial(date: date, zone: zone, seconds: seconds).aspectRatio(1, contentMode: .fit)
                    details(showTime: true)
                }
            case (.digital, _): details(showTime: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .overlay(alignment: .topLeading) {
            if face == .analog && !isWide, let title { cityTag(title) }
        }
    }

    private func details(showTime: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title {
                HStack(spacing: 6) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(ClockZone.offset(of: zone, at: date)).font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            if showTime { digits }
            Text(format(isWide ? "EEEE, d MMMM" : "EEE d MMM").uppercased())
                .font(.caption.weight(.bold)).tracking(1)
                .foregroundStyle(theme.ink)
                .lineLimit(1)
            if isWide && greeting {
                Text(ClockWidget.greeting(hour: hour)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The time, big; seconds and AM/PM ride alongside, smaller.
    private var digits: some View {
        let parts = timeParts
        return HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(parts.main)
                .font(theme.hero(isWide ? 64 : 46, weight: .thin))
                .neonGlow(radius: 6)
            VStack(alignment: .leading, spacing: 0) {
                if let suffix = parts.suffix {
                    Text(suffix).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                }
                if seconds {
                    Text(parts.seconds).font(theme.hero(isWide ? 20 : 15, weight: .medium)).foregroundStyle(theme.ink)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
    }

    private func cityTag(_ title: String) -> some View {
        Text(title).font(.system(size: 9, weight: .bold)).textCase(.uppercase).foregroundStyle(.secondary)
    }

    private var hour: Int {
        var cal = Calendar.current
        cal.timeZone = zone
        return cal.component(.hour, from: date)
    }

    private var timeParts: (main: String, suffix: String?, seconds: String) {
        let f = DateFormatter()
        f.timeZone = zone
        f.locale = Locale.current
        f.dateFormat = use24h ? "HH:mm" : "h:mm"
        let main = f.string(from: date)
        f.dateFormat = "ss"
        let secs = f.string(from: date)
        f.dateFormat = "a"
        return (main, use24h ? nil : f.string(from: date), secs)
    }

    private func format(_ template: String) -> String {
        let f = DateFormatter()
        f.timeZone = zone
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: date)
    }
}

/// A watch face: ticks, the four numbers, and hands; the seconds hand in the widget's color.
struct AnalogDial: View {
    let date: Date
    var zone: TimeZone = .current
    var seconds = true
    @Environment(\.widgetTheme) private var theme

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let r = side / 2
            let angles = ClockZone.hands(date, in: zone)
            ZStack {
                Circle().fill(.primary.opacity(theme.isLight ? 0.04 : 0.07))
                Circle().strokeBorder(theme.hue.opacity(0.35), lineWidth: 1)
                ForEach(0..<60, id: \.self) { i in
                    let major = i % 5 == 0
                    Capsule()
                        .fill(major ? Color.primary.opacity(0.75) : Color.primary.opacity(0.22))
                        .frame(width: major ? 2 : 1, height: major ? r * 0.12 : r * 0.05)
                        .offset(y: -r * (major ? 0.82 : 0.85))
                        .rotationEffect(.degrees(Double(i) * 6))
                }
                if side > 90 {
                    ForEach([12, 3, 6, 9], id: \.self) { n in
                        let a = Double(n) * 30 * .pi / 180
                        Text("\(n)").font(theme.hero(r * 0.2, weight: .medium))
                            .offset(x: sin(a) * r * 0.58, y: -cos(a) * r * 0.58)
                    }
                }
                hand(angle: angles.hour, length: r * 0.5, width: max(3, r * 0.07), color: .primary)
                hand(angle: angles.minute, length: r * 0.74, width: max(2, r * 0.045), color: .primary)
                if seconds {
                    hand(angle: angles.second, length: r * 0.82, width: 1.2, color: theme.hue, tail: r * 0.16)
                        .neonGlow(radius: 4)
                }
                Circle().fill(seconds ? theme.hue : Color.primary).frame(width: r * 0.09, height: r * 0.09)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func hand(angle: Double, length: CGFloat, width: CGFloat, color: Color, tail: CGFloat = 0) -> some View {
        Capsule().fill(color)
            .frame(width: width, height: length + tail)
            .offset(y: -(length - tail) / 2)
            .rotationEffect(.degrees(angle))
            .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
    }
}
