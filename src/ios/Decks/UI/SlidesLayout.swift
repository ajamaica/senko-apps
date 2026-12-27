import SwiftUI

/// Where the slide thumbnails go in the Office app shell: a rail beside the canvas in the wide layout and in a short window
/// (a phone in landscape), a strip under it otherwise. Pure, so SlidesLayoutTests pins it.
enum SlidesLayout {
    static let railWidth = 168.0
    /// How much the strip grows with the text size at most, so the canvas keeps its room.
    static let stripGrowth = 1.45

    /// The strip's height at the default text size.
    static func stripHeight(_ layout: OfficeShellLayout) -> Double { layout == .folded ? 58 : 64 }

    /// The thumbnails stand beside the canvas: wide, or a window too short for a strip and wide enough for the rail.
    static func usesRail(_ layout: OfficeShellLayout, size: CGSize) -> Bool {
        layout == .wide || (size.height < OfficeLayout.compactMaxSpace && size.width >= OfficeLayout.wideMinWidth)
    }

    /// The strip under the canvas: not beside a rail, in a window too short for it, or while the notes are typed (the
    /// keyboard has its room).
    static func usesStrip(_ layout: OfficeShellLayout, size: CGSize, typing: Bool) -> Bool {
        layout != .wide && size.height >= OfficeLayout.compactMaxSpace && !typing
    }

    /// The canvas surround (spec §3.4): neutral light grey, Senko's raised brown in dark. The cream strip/rail sit apart from it.
    // style: exception (Document and canvas content: the grey surround the slide canvas sits on, as presentation editors draw it; not chrome)
    static let surround = SenkoColor.dynamic(0xEDEDED, 0x35312A)
}
