import SwiftUI

/// The Slides shell for a window size, with Office's breakpoints (spec §3.3): the ribbon-era wide layout from
/// 600×480, a thumbnail rail when wide or in a short window that is at least 600 wide, and a strip otherwise, the side panel
/// (Aa as a 320 panel, formatBeside) beside the canvas from 700 wide, and no title row in a window shorter than Office's compact space.
/// Pure, so SlidesLayoutTests pins it; the Android twin is SlidesLayout.kt.
enum SlidesLayout {
    static let railWidth = 168.0
    static let stripHeight = 76.0
    /// Narrower than this (every phone in portrait), Play leaves the bar for ⋯ so Done · Undo · + · Aa · Share · ⋯ fit (spec §10).
    static let playInBarMinWidth = 480.0

    struct Chrome: Equatable {
        var wide: Bool
        var rail: Bool
        var strip: Bool
        var inspectorBeside: Bool
        var inspectorWidth: Double
        var showsTitleRow: Bool
        var redoInBar: Bool
        var playInBar: Bool

        /// Aa opens as the 320 side panel beside the canvas (phone landscape); never with the ribbon.
        var formatBeside: Bool { inspectorBeside && !wide }
    }

    /// `height` is the window's height without the keyboard and `keyboard` the part the keyboard covers: the soft keyboard
    /// never takes the ribbon away (Office decides wide by size class), while the title row and the strip still give way to
    /// it, as Office's compact space does (Ask plan Task 13: the iPad's docked Ask card stays docked with the keyboard up).
    static func chrome(width: Double, height: Double, keyboard: Double = 0) -> Chrome {
        let wide = width >= OfficeLayout.wideMinWidth && height >= OfficeLayout.wideMinHeight
        let roomy = height - keyboard >= OfficeLayout.compactMaxSpace
        return Chrome(wide: wide, rail: wide || (!roomy && width >= OfficeLayout.wideMinWidth), strip: !wide && roomy,
                      inspectorBeside: width >= OfficeLayout.sidePanelMinWidth && (wide || !roomy),
                      inspectorWidth: OfficeLayout.sidePanelWidth, showsTitleRow: roomy, redoInBar: wide,
                      playInBar: width >= playInBarMinWidth)
    }

    /// The chrome for what the editor measures: its `visible` size (above the keyboard) and the same window's height without
    /// the keyboard (`fullHeight`, 0 until measured, then the visible height stands in for it).
    static func chrome(visible: CGSize, fullHeight: Double) -> Chrome {
        let height = max(fullHeight, visible.height)
        return chrome(width: visible.width, height: height, keyboard: height - visible.height)
    }

    /// The slide strip under the canvas shows, except on a phone while Ask Senko's card is up: the card sits over the
    /// strip, and a thumbnail's ember edge peeked out beside it (S4 critique #16). Android twin: SlidesLayout.showsStrip.
    static func showsStrip(_ chrome: Chrome, askOpen: Bool) -> Bool { chrome.strip && (chrome.wide || !askOpen) }

    /// The canvas surround (spec §3.4): neutral light grey, Senko's raised brown in dark. The cream strip/rail sit apart from it.
    // style: exception (Document and canvas content: the grey surround the slide canvas sits on, as presentation editors draw it; not chrome)
    static let surround = SenkoColor.dynamic(0xEDEDED, 0x35312A)
}
