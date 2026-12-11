import SwiftUI

/// How the screen moves from one style to the next. Every kind only fades,
/// moves or scales pages that are already built, so a switch stays cheap.
enum StyleTransition: String, Equatable {
    /// No animation (launch, snapshots, `animated: false`).
    case none
    /// Widgets drift sideways toward the new style's place in the picker; the wallpaper crossfades.
    case slide
    /// Into a calm style: the new screen settles in from slightly larger, like the world narrowing.
    case zoomIn
    /// Out of a calm style: the old screen falls away behind.
    case zoomOut
    /// Into a dark, cinematic style: the lights go down, then the new screen comes up.
    case throughBlack

    /// The transition for going from `from` to `to`. Slides take their direction
    /// from the picker order (see `hiddenOffset`).
    static func between(_ from: Style?, _ to: Style) -> StyleTransition {
        guard let from, from.id != to.id else { return .none }
        if isCinematic(to) && !isCinematic(from) { return .throughBlack }
        if isCalm(to) && !isCalm(from) { return .zoomIn }
        if isCalm(from) && !isCalm(to) { return .zoomOut }
        return .slide
    }

    /// Dark, screen-first styles (Media, and custom styles in the dark look without a headline).
    static func isCinematic(_ s: Style) -> Bool {
        s.id == "media" || (!s.isBuiltIn && s.look == .dark && s.headline == .none)
    }

    /// Styles meant for concentration (Focus, and any style that pauses apps).
    static func isCalm(_ s: Style) -> Bool {
        s.id == "focus" || !s.blockedApps.isEmpty
    }

    var duration: Double {
        switch self {
        case .none: 0
        case .slide: 0.34
        case .zoomIn, .zoomOut: 0.42
        case .throughBlack: 0.62
        }
    }

    /// Animation for the wallpaper and headline crossfade.
    var wallpaperAnimation: Animation? {
        switch self {
        case .none: nil
        case .throughBlack: .easeInOut(duration: 0.2).delay(0.16)
        default: .easeInOut(duration: duration)
        }
    }

    /// Animation for a page of widgets appearing or leaving.
    func pageAnimation(arriving: Bool) -> Animation? {
        switch self {
        case .none: nil
        // The new widgets wait for the dark, then come up with the lights.
        case .throughBlack: arriving ? .easeOut(duration: 0.34).delay(0.24) : .easeIn(duration: 0.16)
        case .slide: .spring(response: duration, dampingFraction: 0.9)
        default: .easeInOut(duration: duration)
        }
    }

    /// Where a hidden page rests, so it moves the right way when it's shown or
    /// hidden. It depends only on the page (not on the last transition), so an
    /// animation always starts from where the page really is.
    /// `side` is −1 when the page is before the shown style in the picker, +1 after.
    static func hiddenOffset(of page: Style, side: Int, width: CGFloat) -> CGFloat {
        isCalm(page) || isCinematic(page) ? 0 : CGFloat(side) * min(72, width * 0.045)
    }

    /// Calm pages settle in from slightly larger; the rest rise from slightly smaller.
    static func hiddenScale(of page: Style) -> CGFloat {
        isCalm(page) ? 1.05 : (isCinematic(page) ? 1 : 0.985)
    }

    /// The wallpaper coming in.
    var wallpaperTransition: AnyTransition {
        switch self {
        case .zoomIn: .asymmetric(insertion: .scale(scale: 1.06).combined(with: .opacity), removal: .opacity)
        case .zoomOut: .asymmetric(insertion: .opacity, removal: .scale(scale: 0.94).combined(with: .opacity))
        default: .opacity
        }
    }
}
