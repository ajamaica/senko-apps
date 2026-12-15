import UIKit

/// The editor's font size: its 13 pt base at the person's Dynamic Type size, times the pinch zoom saved on this device
/// (app preferences, never the project), kept between 12 and 28 pt. Line numbers follow at 11/13 of it. Android twin:
/// code/ui/CodeEditorFont.kt.
enum CodeEditorFont {
    static let base: CGFloat = 13
    static let range: ClosedRange<CGFloat> = 12...28
    /// The UserDefaults key of the saved zoom (1 when none was saved).
    static let zoomKey = "codeEditorZoom"

    /// The base after Dynamic Type for `traits` (the body style's scaling).
    static func scaledBase(for traits: UITraitCollection?) -> CGFloat {
        UIFontMetrics(forTextStyle: .body).scaledValue(for: base, compatibleWith: traits)
    }

    /// The point size for a scaled base and a zoom, within `range`.
    static func pointSize(scaledBase: CGFloat, zoom: CGFloat) -> CGFloat {
        min(max(scaledBase * zoom, range.lowerBound), range.upperBound)
    }

    /// The zoom that gives `size` (a pinch's result, kept within `range`) at `scaledBase`.
    static func zoom(for size: CGFloat, scaledBase: CGFloat) -> CGFloat {
        pointSize(scaledBase: scaledBase, zoom: size / scaledBase) / scaledBase
    }

    static func savedZoom(_ defaults: UserDefaults = .standard) -> CGFloat {
        let value = defaults.double(forKey: zoomKey)
        return value > 0 ? CGFloat(value) : 1
    }

    static func save(zoom: CGFloat, _ defaults: UserDefaults = .standard) {
        defaults.set(Double(zoom), forKey: zoomKey)
    }
}
