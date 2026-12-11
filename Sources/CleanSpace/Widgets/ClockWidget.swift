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
    @Environment(\.nativeLook) private var native

    var body: some View {
        let seconds = widget.bool("seconds", false)
        TimelineView(.periodic(from: .now, by: seconds ? 1 : 10)) { context in
            face(at: context.date, seconds: seconds)
        }
    }

    private func face(at date: Date, seconds: Bool) -> AnyView {
        let zone = ClockZone.zone(widget.string("timezone"))
        let title = ClockZone.title(id: widget.string("timezone"), label: widget.string("label"))
        let content = ClockContent(date: date, size: widget.size.design,
                                   face: widget.string("face", "digital") == "analog" ? .analog : .digital,
                                   zone: zone, title: native ? nil : title,
                                   use24h: widget.bool("24h", true), seconds: seconds,
                                   greeting: widget.bool("greeting", true))
        return native ? AnyView(ClockNative(date: date, zone: zone, title: title, size: widget.size.design, face: AnyView(content)))
                      : AnyView(content)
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
    @Environment(\.cardHasBand) private var hasBand

    private var isWide: Bool { size.w >= 4 }

    var body: some View {
        Group {
            switch (face, isWide) {
            case (.analog, false):
                AnalogDial(date: date, zone: zone, seconds: seconds)
                    .overlay(alignment: .topLeading) { if let title { M3Chip(text: title, tonal: true) } }
            case (.analog, true):
                HStack(spacing: 16) {
                    AnalogDial(date: date, zone: zone, seconds: seconds).aspectRatio(1, contentMode: .fit)
                    details
                }
            case (.digital, false): stacked
            case (.digital, true): details
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    // Small: hours over minutes, big and bold, in two of the scheme's colors.
    private var stacked: some View {
        let parts = timeParts
        let hm = parts.main.split(separator: ":").map(String.init)
        return VStack(alignment: .leading, spacing: -10) {
            if let title {
                M3Chip(text: title, tonal: true).padding(.bottom, 14)
            }
            Text(hm.first ?? "").foregroundStyle(theme.m3.primary)
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(hm.last ?? "").foregroundStyle(theme.m3.tertiary)
                if seconds {
                    Text(parts.seconds).font(theme.type.display(16, .bold)).foregroundStyle(theme.m3.onSurfaceVariant)
                }
            }
        }
        .font(theme.type.display(hasBand ? (title == nil ? 44 : 34) : (title == nil ? 58 : 44), .bold))
        .neonGlow(theme.m3.primary, radius: 6)
        .lineLimit(1).minimumScaleFactor(0.5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    // Medium and Wide: the time on one line, the date as a chip, a greeting.
    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            if hasBand {
                // On the band: the city (or the date) as the band's chip.
                M3Header(title: title ?? "Clock", symbol: "clock") {
                    if title != nil {
                        M3Chip(text: ClockZone.offset(of: zone, at: date), tonal: true)
                    } else {
                        M3Chip(text: format("EEE d MMM"), tonal: true)
                    }
                }
            } else {
            HStack(spacing: 6) {
                if let title {
                    M3Chip(text: title)
                    Text(ClockZone.offset(of: zone, at: date))
                        .font(theme.type.label(12, .medium)).foregroundStyle(theme.m3.onSurfaceVariant)
                } else {
                    M3Chip(text: format("EEE d MMM"), symbol: "calendar", tonal: true)
                }
            }
            .lineLimit(1)
            }
            Spacer(minLength: 0)
            digits
            if isWide && greeting {
                Text(title == nil ? ClockWidget.greeting(hour: hour) : format("EEEE, d MMMM"))
                    .font(theme.type.label(14, .medium)).foregroundStyle(theme.m3.onSurfaceVariant).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// Hours in primary, minutes in tertiary; seconds and AM/PM ride alongside.
    private var digits: some View {
        let parts = timeParts
        let hm = parts.main.split(separator: ":").map(String.init)
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(hm.first ?? "").foregroundStyle(theme.m3.primary)
            Text(":").foregroundStyle(theme.m3.onSurfaceVariant.opacity(0.6))
            Text(hm.last ?? "").foregroundStyle(theme.m3.tertiary)
            VStack(alignment: .leading, spacing: 0) {
                if let suffix = parts.suffix {
                    Text(suffix).font(theme.type.label(12, .bold)).foregroundStyle(theme.m3.onSurfaceVariant)
                }
                if seconds {
                    Text(parts.seconds).font(theme.type.display(18, .bold)).foregroundStyle(theme.m3.onSurfaceVariant)
                }
            }
            .padding(.leading, 6)
        }
        .font(theme.type.display(hasBand ? 52 : (isWide ? 62 : 48), .bold))
        .neonGlow(theme.m3.primary, radius: 6)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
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

/// Material's clock face: a scalloped dial, thick rounded hands in two colors,
/// and the seconds as a dot running round the edge.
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
                ExpressiveShape(kind: .sunny).fill(theme.m3.surfaceContainerHighest)
                ForEach(0..<12, id: \.self) { i in
                    Circle()
                        .fill(theme.m3.onSurfaceVariant.opacity(i % 3 == 0 ? 0.7 : 0.3))
                        .frame(width: r * (i % 3 == 0 ? 0.07 : 0.045), height: r * (i % 3 == 0 ? 0.07 : 0.045))
                        .offset(y: -r * 0.76)
                        .rotationEffect(.degrees(Double(i) * 30))
                }
                hand(angle: angles.hour, length: r * 0.46, width: max(6, r * 0.16), color: theme.m3.primary)
                hand(angle: angles.minute, length: r * 0.68, width: max(4, r * 0.1), color: theme.m3.tertiary)
                Circle().fill(theme.m3.onSurface).frame(width: r * 0.1, height: r * 0.1)
                if seconds {
                    Circle().fill(theme.m3.primary)
                        .frame(width: r * 0.11, height: r * 0.11)
                        .offset(y: -r * 0.88)
                        .rotationEffect(.degrees(angles.second))
                        .neonGlow(theme.m3.primary, radius: 4)
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func hand(angle: Double, length: CGFloat, width: CGFloat, color: Color) -> some View {
        Capsule().fill(color)
            .frame(width: width, height: length + width / 2)
            .offset(y: -(length - width / 2) / 2)
            .rotationEffect(.degrees(angle))
            .neonGlow(color, radius: 4)
    }
}
