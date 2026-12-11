import SwiftUI

/// How many items list widgets ask their source for: enough to fill a widget
/// stretched to the whole screen.
enum WidgetFetch {
    static let limit = 50
}

/// A widget's proportions, for widgets that lay out differently when wide or tall.
enum WidgetShape {
    case square, wide, tall

    static func of(_ size: WidgetSize) -> WidgetShape {
        let w = Double(size.w), h = Double(size.h)
        if w >= 1.8 * h { return .wide }
        if h >= 1.8 * w { return .tall }
        return .square
    }
}

/// Column counts for grid lists (Drive, Keep, Reminders): one more per `minItem` of width.
enum GridFill {
    static func columns(width: CGFloat, minItem: CGFloat) -> Int {
        guard minItem > 0 else { return 1 }
        return max(1, Int(width / minItem))
    }
}

private struct EditingWidgetsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while the home screen is in edit mode: lists hold still so drags move the widget.
    var isEditingWidgets: Bool {
        get { self[EditingWidgetsKey.self] }
        set { self[EditingWidgetsKey.self] = newValue }
    }
}

/// Test hook: how many rows the last `FillingList` drew.
@MainActor
enum FillingListProbe {
    static var lastCount = 0
}

/// Every item, one under another, filling the widget; it scrolls when there are
/// more than fit (and not while editing), otherwise the rows are clipped.
struct FillingList<Item: Identifiable, Row: View>: View {
    let items: [Item]
    var spacing: CGFloat
    let scrolls: Bool
    let row: (Item) -> Row

    init(_ items: [Item], spacing: CGFloat = 6, scrolls: Bool, @ViewBuilder row: @escaping (Item) -> Row) {
        self.items = items
        self.spacing = spacing
        self.scrolls = scrolls
        self.row = row
    }

    var body: some View {
        FillingListProbe.lastCount = items.count
        return GoogleScroll(scrolls: scrolls) {
            VStack(spacing: spacing) {
                ForEach(items) { row($0) }
            }
        }
    }
}
