import SwiftUI
import UIKit

/// The ember Senko mark (the `SenkoMark` asset), drawn as a template image so it takes the tint: Senko's own
/// recommendations and actions (Ask Senko in the editors, the thinking card, Senko's history steps) wear it, never a
/// sparkle (docs/design/senko-interface.md).
enum SenkoMark {
    static let name = "SenkoMark"

    static func image(size: SenkoMarkSize) -> some View {
        Image(name).renderingMode(.template).resizable().scaledToFit().frame(width: size.points, height: size.points)
    }

    /// A mark that grows with the text size from one of the named sizes, as `textStyle` does, never past `cap`.
    static func scaledImage(base: SenkoMarkSize, relativeTo textStyle: Font.TextStyle, upTo cap: SenkoMarkSize? = nil) -> some View {
        SenkoScaledMark(base: base, textStyle: textStyle, cap: cap)
    }

    #if !os(watchOS)
    /// For UIKit buttons: the mark drawn at `size`, as a template image.
    @MainActor
    static func uiImage(size: SenkoMarkSize) -> UIImage? {
        guard let mark = UIImage(named: name) else { return nil }
        let bounds = CGSize(width: size.points, height: size.points)
        return UIGraphicsImageRenderer(size: bounds).image { _ in mark.draw(in: CGRect(origin: .zero, size: bounds)) }
            .withRenderingMode(.alwaysTemplate)
    }
    #endif
}

/// The sizes the Senko mark is drawn at: the icon tokens, the mode control's glyph and two brand sizes that are not icon tokens. App code names
/// one; it never passes a number.
struct SenkoMarkSize: Equatable {
    let points: CGFloat

    private init(_ points: CGFloat) { self.points = points }

    static let small = Self(SenkoIconSize.small)
    static let inline = Self(SenkoIconSize.inline)
    static let control = Self(SenkoIconSize.control)
    static let large = Self(SenkoIconSize.large)
    static let display = Self(SenkoIconSize.display)
    static let hero = Self(SenkoIconSize.hero)
    /// 20: a mode control's glyph (`SenkoModeControl`; its system symbols draw at the same size).
    static let mode = Self(SenkoIconSize.large - 4)
    /// 35: an empty state's mark (`SenkoEmptyState`, Code's Senko chat, the model picker with nothing searched).
    static let emptyState = Self(35)
    /// 56: the mark above the "Senko" wordmark (the browser's start page).
    static let lockup = Self(56)

    /// A named size grown by the text size (`scale`: the scaled size over the base), never past `cap`. Only the
    /// Style layer scales a mark (`SenkoMark.scaledImage`), so app code cannot pass a number.
    fileprivate func scaled(by scale: CGFloat, upTo cap: SenkoMarkSize?) -> Self {
        let grown = points * scale
        return Self(min(grown, cap?.points ?? grown))
    }
}

/// `SenkoMark.scaledImage`: the scaled metric lives here, built on a named size.
private struct SenkoScaledMark: View {
    let base: SenkoMarkSize
    let cap: SenkoMarkSize?
    @ScaledMetric private var scale: CGFloat

    init(base: SenkoMarkSize, textStyle: Font.TextStyle, cap: SenkoMarkSize?) {
        self.base = base
        self.cap = cap
        _scale = ScaledMetric(wrappedValue: 1, relativeTo: textStyle)
    }

    var body: some View {
        SenkoMark.image(size: base.scaled(by: scale, upTo: cap))
    }
}
