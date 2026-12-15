import CoreGraphics
import Foundation

/// The Videos editor's arrangements (spec §4.3; the rule both platforms pin in src/shared/videos/ui/layout-cases.json).
/// `wide`: tool column, monitor and transport beside the inspector, a full-width timeline below (iPad, unfolded
/// foldables). `landscape`: a short window (phone landscape): monitor column, timeline, rail. `compact`: the phone's
/// column with the tool strip below. `tabletop`: a half-open fold, the preview above the crease and the timeline on the
/// flat half (`VideosLayout.tabletopSplit`).
enum VideosLayoutMode: String, Equatable { case compact, wide, landscape, tabletop }

/// The wide inspector's tabs (V4): the media list, the open form or the selected clip, and History.
enum VideoInspectorTab: String, CaseIterable { case media, properties, history }

enum VideosLayout {
    /// Same breakpoints as the Photos editor (ImagesLayout): wide from 700 × 480 of editor area.
    static let wideMinWidth: CGFloat = 700
    static let wideMinHeight: CGFloat = 480
    /// A crease must leave this much above it (the preview) and below it (transport, timeline and tools); WindowMetrics'
    /// `tabletopCrease` applies the same thresholds.
    static let tabletopMinAbove: CGFloat = 160
    static let tabletopMinBelow: CGFloat = 140

    /// Tabletop: the room the flat half keeps above an on-screen keyboard (Photos' `TABLETOP_TYPING_ROOM`; Android twin).
    static let tabletopTypingRoom: CGFloat = 220
    /// Tabletop: each half stays this far from the crease, so nothing (a title's handles, the transport) sits on the hinge.
    static let tabletopCreaseGap: CGFloat = 8

    /// Tabletop's halves, from the editor area's top: the upright half ends at `upper` (the monitor fits above it, the
    /// title line sits in the bar), the flat half starts at `flatTop` (transport, timeline panel, context bar, tool strip).
    struct TabletopSplit: Equatable {
        var upper: CGFloat
        var flatTop: CGFloat
    }

    /// The split around `crease` for an area `visible` points tall above the keyboard (`keyboard`: its height, 0 when
    /// none). With the keyboard up the flat half keeps `tabletopTypingRoom` above it, the upright half giving way, but
    /// never under `tabletopMinAbove`, so a title typed on the preview stays in view. Pinned in layout-cases.json.
    static func tabletopSplit(crease: CGFloat, visible: CGFloat, keyboard: CGFloat) -> TabletopSplit {
        let line = keyboard > 0 ? min(crease, max(tabletopMinAbove, visible - tabletopTypingRoom - tabletopCreaseGap)) : crease
        return TabletopSplit(upper: line - tabletopCreaseGap, flatTop: line + tabletopCreaseGap)
    }

    /// A partial-height sheet floats this far above the bottom safe inset (measured on iOS 27.1: a `.height(h)` sheet's
    /// top sits h + 8 above the safe area's bottom).
    static let sheetFloatInset: CGFloat = 8
    /// Tabletop: a sheet's one detent. A detent's height counts from the bottom safe inset, as the editor area's height
    /// does, so it is the area's height (`areaHeight`, keyboard counted in) less `flatTop` and the sheet's float inset:
    /// the sheet's top lands on `flatTop` and never covers the preview (pinned by testTabletopFormSheetStaysBelowCrease).
    static func tabletopSheetHeight(areaHeight: CGFloat, flatTop: CGFloat) -> CGFloat {
        max(0, areaHeight - flatTop - sheetFloatInset)
    }

    /// Tabletop: a sheet's detent while an on-screen keyboard is up. A sheet keeps its detent height and rides up over the
    /// keyboard, so the detent gives the keyboard's height back to keep the top on the flat half, but never under
    /// `tabletopTypingSheetMin` (the content scrolls). Android twin: `tabletopTypingPanelMax`. Pinned in layout-cases.json.
    static func tabletopTypingSheetHeight(cap: CGFloat, keyboard: CGFloat) -> CGFloat {
        max(tabletopTypingSheetMin, cap - keyboard)
    }
    static let tabletopTypingSheetMin: CGFloat = 120

    /// The viewer panel's bar under the picture: the playhead's timecode, the transport and the sequence's length
    /// (`VideoViewerBar`). Every formula below keeps this much for it (they kept 72 for the old transport row).
    static let viewerBarHeight: CGFloat = 48

    /// Tabletop: the least flat half (at rest) that holds the viewer bar (48), its spacing (12), the context bar (48), the
    /// tool strip (64) and the timeline's header row (64). A shorter one scrolls, as large text does.
    static let tabletopFlatMin: CGFloat = viewerBarHeight + 12 + 48 + 64 + 64
    /// Whether tabletop's flat half scrolls (transport and timeline; the context bar and the tool strip stay pinned) for an
    /// area `height` tall (keyboard counted in, so typing never switches it) and `crease`.
    static func tabletopFlatScrolls(height: CGFloat, crease: CGFloat, accessibility: Bool) -> Bool {
        accessibility || height - (crease + tabletopCreaseGap) < tabletopFlatMin
    }

    /// The arrangement for an editor area of `width` × `height` points (`height` from `layoutHeight`, so an on-screen
    /// keyboard never changes it). `crease`: the y of a half-open fold's crease from the area's top, nil when the device
    /// lies flat; tabletop comes first and keeps its split at any text size. Accessibility text sizes never get the wide
    /// arrangement (its side columns would squeeze the text); a short landscape window keeps its rail either way.
    /// `minWidth`: the wide threshold, overridable only by the UI tests' `-videosDebugWideMinWidth` (`debugWideMinWidth`).
    static func mode(width: CGFloat, height: CGFloat, accessibility: Bool, crease: CGFloat?,
                     minWidth: CGFloat = wideMinWidth) -> VideosLayoutMode {
        if let crease, crease >= tabletopMinAbove, height - crease >= tabletopMinBelow { return .tabletop }
        if !accessibility && width >= minWidth && height >= wideMinHeight { return .wide }
        if width > height && height < wideMinHeight { return .landscape }
        return .compact
    }

    /// The height the mode is chosen for: the visible height plus an on-screen keyboard's (0 when none), so typing never
    /// flips the arrangement (B6). The editor counts a bottom inset over 100 as a keyboard (the Photos rule).
    static func layoutHeight(visible: CGFloat, keyboard: CGFloat) -> CGFloat { visible + keyboard }
    /// A bottom safe-area inset above this is an on-screen keyboard (the home indicator and a hardware keyboard's
    /// shortcut bar stay under it).
    static let keyboardInset: CGFloat = 100
    /// The keyboard term of `layoutHeight`: the DEBUG seam's height when set (`-videosDebugKeyboardHeight`), else the
    /// editor's bottom inset when it is over `keyboardInset`, else 0. The editor turns the seam off while a real keyboard
    /// is up (a simulator without a hardware keyboard raises one when a test types), so the two never add up.
    static func keyboardHeight(bottomInset: CGFloat, debug: CGFloat?) -> CGFloat {
        if let debug, debug > 0 { return debug }
        return bottomInset > keyboardInset ? bottomInset : 0
    }

    /// The compact timeline's least room at the standard text size: its header row 48, ruler 32, two track rows 2 × 58 and
    /// paddings 16.
    static let compactTimelineMin: CGFloat = 212

    /// The compact timeline's least room at Dynamic Type scale `textScale` (the caption's size over the standard one, as
    /// the timeline's `@ScaledMetric`s grow): the header row (48; from 1.3 the zoom control wraps under the timecode and
    /// status: 36·s + 8 + 44), the ruler (32·s, at most 64), two track rows (52·s, at most 96, + 6 each) and 16 of
    /// paddings. Android's twin is `VideosLayout.compactTimelineMin(fontScale)`.
    static func compactTimelineMin(textScale: CGFloat) -> CGFloat {
        let s = min(2, max(1, textScale))
        let header = s >= 1.3 ? 36 * s + 8 + 44 : 48
        return header + min(32 * s, 64) + 2 * (min(52 * s, 96) + 6) + 16
    }

    /// The phone column's monitor: 40 % of the height, a 16:9 frame of the column inside its 12pt paddings, and never so
    /// tall that the timeline loses its header, ruler and two tracks at the current text size (the viewer bar, spacing 24),
    /// at least 120. Android twin (with its font-scale floor).
    static func compactMonitorHeight(width: CGFloat, height: CGFloat, textScale: CGFloat = 1) -> CGFloat {
        max(120, min(height * 0.4, (width - 24) * 9 / 16, height - viewerBarHeight - 24 - compactTimelineMin(textScale: textScale)))
    }

    /// The wide arrangement's tool column (left: 52-point tiles in a 60-point rail) and inspector (right).
    static let wideToolColumn: CGFloat = 60
    static let wideToolTile: CGFloat = 52
    /// Landscape's tool rail (trailing), whose tiles keep their labels on up to two lines.
    static let landscapeToolRail: CGFloat = 80
    static let wideInspectorWidth: CGFloat = 320
    /// One transport button's slot in the viewer bar; its Style button's 48-point target reaches into the gaps.
    static let transportSlot: CGFloat = 44
    /// One slot of the timeline toolbar (clip actions, ripple, zoom, the zoom slider's height): the transport's 44, so
    /// the bar keeps its base width.
    static let barSlot: CGFloat = transportSlot
    /// The viewer bar's transport: three 44-point slots 4 points apart.
    static let viewerTransportWidth: CGFloat = 3 * transportSlot + 2 * 4
    /// Whether the viewer bar (`width` inside its side padding) has room for the sequence's length beside the playhead's
    /// timecode and the transport, each timecode `timecode` wide, 8 points apart; else the length goes first.
    static func viewerBarShowsLength(width: CGFloat, timecode: CGFloat) -> Bool {
        width >= 2 * timecode + viewerTransportWidth + 2 * 8
    }
    /// The wide arrangement's monitor column: the width less the tool column, the inspector and the four 12pt gaps
    /// (window edge | tools | monitor | inspector | window edge).
    static func wideMonitorColumn(width: CGFloat, inspector: CGFloat = debugWideInspectorWidth) -> CGFloat {
        max(0, width - wideToolColumn - inspector - 4 * 12)
    }

    /// Where the floating notice card goes in a workspace `width` wide: its frame's leading offset and width, its 12pt
    /// side paddings included, so the card covers the monitor's column only (tour item 7: never the wide media list,
    /// the inspector, the tool column or the rail). Android twin `VideosLayout.noticeFrame`.
    static func noticeFrame(mode: VideosLayoutMode, width: CGFloat) -> (x: CGFloat, width: CGFloat) {
        switch mode {
        // Tabletop: the monitor spans the upper half's width, as the phone column's does.
        case .compact, .tabletop: (0, width)
        // It ends where the monitor column does (12 + 0.42·w).
        case .landscape: (0, width * 0.42 + 24)
        // It starts where the monitor does (12 + tool column + 12) and spans its column, ending before the inspector.
        case .wide: (12 + wideToolColumn + 12 - 12, wideMonitorColumn(width: width) + 24)
        }
    }

    /// The floating notice's top offset in the workspace: 8pt below the monitor's top edge (the monitor sits 8pt down in
    /// the compact column, 12pt in the others; tabletop's sits 12pt down in the upper half). Android twin
    /// `VideosLayout.noticeTop`.
    static func noticeTop(mode: VideosLayoutMode) -> CGFloat {
        switch mode {
        case .compact: 16
        // Tabletop's monitor sits 12 down in the upright half (a scrolling flat half shows its notices inline instead).
        case .tabletop: 20
        case .wide, .landscape: 20
        }
    }

    /// The wide arrangement's monitor: 55 % of the height (less the viewer bar), never taller than a 16:9 frame of its
    /// column, so the timeline below takes the rest of the height.
    static func wideMonitorHeight(column: CGFloat, height: CGFloat) -> CGFloat {
        max(120, min(height * 0.55 - viewerBarHeight, column * 9 / 16))
    }

    /// The wide top row (the viewer panel beside the inspector): the monitor and its bar, but at least half the
    /// workspace, so the inspector has room for a form beside a narrow monitor column (an unfolded fold).
    static func wideTopHeight(monitor: CGFloat, height: CGFloat) -> CGFloat { max(monitor + viewerBarHeight, height * 0.5) }

    /// What the landscape column keeps under its monitor: the viewer bar and the gaps around it (64; they kept 136 with
    /// the old 72-point transport row).
    static let landscapeTransportRoom: CGFloat = viewerBarHeight + 64

    /// The landscape arrangement's monitor: never taller than a 16:9 frame of its `column`, and leaving the transport its
    /// room in a workspace `height` tall; at least 80. With Ask Senko's sheet open, `askReserve` is how far the collapsed
    /// sheet reaches over the workspace's foot: the monitor gives that up too, down to 48, so the transport stays above
    /// the sheet and in reach (phase 4 plan, "Videos landscape").
    static func landscapeMonitorHeight(height: CGFloat, column: CGFloat, askReserve: CGFloat) -> CGFloat {
        max(askReserve > 0 ? landscapeAskMonitorMin : 80, min(height - landscapeTransportRoom - askReserve, column * 9 / 16))
    }

    /// The landscape monitor's least while Ask Senko's sheet takes the workspace's foot.
    static let landscapeAskMonitorMin: CGFloat = 48
}

extension VideosLayout {
    /// The crease across the editor's area (y from its top), from the hinge posture and where the area sits in its
    /// window: `WindowMetrics.tabletopCrease` (half-open, inner display in landscape). nil when there is none.
    /// Debug builds only: `-videosDebugTabletopAnyWindow YES` with `-debug.hingePosture partiallyOpen` takes the
    /// window's midline on any window, so a UI test can lay out tabletop on the Duo simulator (it boots folded).
    static func crease(posture: HingePosture, windowSize: CGSize, frameInWindow frame: CGRect) -> CGFloat? {
        if let crease = WindowMetrics.tabletopCrease(posture: posture, windowSize: windowSize, frameInWindow: frame) {
            return crease
        }
        #if DEBUG
        if posture == .partiallyOpen, frame.height > 0, UserDefaults.standard.bool(forKey: "videosDebugTabletopAnyWindow") {
            return windowSize.height / 2 - frame.minY
        }
        #endif
        return nil
    }

    /// Debug builds only: `-videosDebugWideMinWidth <points>` lowers (or raises) the wide threshold, so the Duo simulator
    /// (466 and 669 points wide) can lay out the wide arrangement.
    static var debugWideMinWidth: CGFloat {
        #if DEBUG
        let value = UserDefaults.standard.double(forKey: "videosDebugWideMinWidth")
        return value > 0 ? CGFloat(value) : wideMinWidth
        #else
        return wideMinWidth
        #endif
    }

    /// Debug builds only: `-videosDebugWideInspectorWidth <points>` narrows (or widens) the wide inspector, so a UI test
    /// that forces wide onto the folded Duo's outer display (382 points after its side rail) leaves the monitor a real
    /// column. Release builds always use `wideInspectorWidth`.
    static var debugWideInspectorWidth: CGFloat {
        #if DEBUG
        let value = UserDefaults.standard.double(forKey: "videosDebugWideInspectorWidth")
        return value > 0 ? CGFloat(value) : wideInspectorWidth
        #else
        return wideInspectorWidth
        #endif
    }
}
