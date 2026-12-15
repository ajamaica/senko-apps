import SwiftUI
import UIKit

/// Senko Style 1.0 fit text (Android twin: `SenkoFitText`): a role's font shrunk to fit a fixed room rather than cut
/// or spill, never under `SenkoType.fitFloor` (9). For a label whose room is fixed by its control (the Slides ribbon
/// tile's caption, laid out in a fixed-height row). Prose never uses it: prose wraps.
enum SenkoFitText {
    /// `font` drawn at `scale` of its size (a fitted box's scale, at most 1), never under the fit floor.
    static func font(_ font: UIFont, scale: CGFloat) -> UIFont {
        font.withSize(max(SenkoType.fitFloor, font.pointSize * min(1, scale)))
    }

    /// `font` as is when one line of it fits `room` points of height; otherwise shrunk (to a tenth of a point) until
    /// it does, never under the fit floor.
    static func font(_ font: UIFont, lineHeightAtMost room: CGFloat) -> UIFont {
        guard font.lineHeight > room else { return font }
        return font.withSize(max(SenkoType.fitFloor, floor(font.pointSize * room / font.lineHeight * 10) / 10))
    }
}

/// How far a SwiftUI label whose room is fixed by its control (a tile's or tab's caption, a timecode, a figure in a
/// tile or a fixed-height row) shrinks before it would cut or spill: a share of its size, full size wherever it fits.
/// App code names a degree with `.senkoFit(_:)`; it never passes its own `minimumScaleFactor`. Prose and labels with
/// room to wrap or truncate never use it.
enum SenkoFitScale: CaseIterable {
    /// 85 %: a two-line ribbon caption (Slides, Sheets), a stacked panel tab, the tool row's label.
    case slight
    /// 80 %: a one-line caption in a tile or chip, a figure in a card, a fixed-height choice row.
    case moderate
    /// 70 %: a caption in the narrowest tiles, the timecode beside the transport, a countdown in its fixed line.
    case strong
    /// 60 %: a reading that must stay whole in a small tile (Health, Sense), the phone's five mode tabs, the dial
    /// readout, the Videos layouts a `ViewThatFits` falls back to.
    case most

    var factor: CGFloat {
        switch self {
        case .slight: 0.85
        case .moderate: 0.8
        case .strong: 0.7
        case .most: 0.6
        }
    }
}

extension View {
    /// Shrinks the text inside to fit its fixed room, down to `scale` of its size; nil keeps it at full size.
    func senkoFit(_ scale: SenkoFitScale?) -> some View {
        minimumScaleFactor(scale?.factor ?? 1)
    }
}
