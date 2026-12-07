import SwiftUI

struct ClockWidget: View {
    let widget: WidgetInstance

    var body: some View {
        let seconds = widget.bool("seconds", false)
        let wide = widget.size.w >= 4
        TimelineView(.periodic(from: .now, by: seconds ? 1 : 10)) { context in
            VStack(alignment: .leading, spacing: 2) {
                let label = widget.string("label")
                if !label.isEmpty {
                    Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                }
                Text(format(context.date, pattern: timePattern))
                    .font(.system(size: wide ? 64 : 40, weight: .thin, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                Text(format(context.date, pattern: wide ? "EEEE, MMMM d" : "EEE, MMM d"))
                    .font(.headline)
                    .foregroundStyle(.secondary)
                if wide && widget.bool("greeting", true) {
                    Text(Self.greeting(hour: Calendar.current.dateComponents(in: timeZone, from: context.date).hour ?? 12))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private var timeZone: TimeZone {
        TimeZone(identifier: widget.string("timezone")) ?? .current
    }

    private var timePattern: String {
        switch (widget.bool("24h", true), widget.bool("seconds", false)) {
        case (true, true): "HH:mm:ss"
        case (true, false): "HH:mm"
        case (false, true): "h:mm:ss a"
        case (false, false): "h:mm a"
        }
    }

    private func format(_ date: Date, pattern: String) -> String {
        let f = DateFormatter()
        f.timeZone = timeZone
        f.setLocalizedDateFormatFromTemplate(pattern)
        if pattern.hasPrefix("HH") || pattern.hasPrefix("h:") { f.dateFormat = pattern }
        return f.string(from: date)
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
