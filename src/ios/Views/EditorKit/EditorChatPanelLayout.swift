import CoreGraphics
import SwiftUI
import UIKit

/// The panel's ids after `<idPrefix>.`, in the order of src/shared/editor/chat-panel-ids.json, which pins them for both
/// platforms (Android twin: EditorChatPanelId). The panel's views take every id from here.
enum EditorChatPanelID: String, CaseIterable {
    case panel, grabber, header, context, model, expand, collapse, close, transcript, earlier, chip
    case chipRemove = "chip.remove"
    case updated, undo, undoOff, composer, field, send, stop, attach, mic, editExit
    /// "Open AI Settings" after a send found no model set up.
    case settings
    /// Hides the panel and leaves Senko working, in the ✕'s place (the Browser: `onMinimize`).
    case minimize

    /// `<prefix>.<id>`, as the panel sets it ("slides.ask" → "slides.ask.panel").
    func id(_ prefix: String) -> String { "\(prefix).\(rawValue)" }

    /// An empty-state suggestion row (EditorPanelSuggestion): `<prefix>.suggestion.<suggestion id>`. Not a case: the
    /// shared id list (src/shared/editor/chat-panel-ids.json) names the panel's fixed parts.
    static func suggestion(_ prefix: String, _ suggestionID: String) -> String { "\(prefix).suggestion.\(suggestionID)" }
}

/// The phone sheet's three resting heights.
enum EditorChatDetent: CaseIterable {
    case collapsed, half, full
}

/// The phone sheet's detent math, kept apart from the views so Android (EditorChatSheetMetrics.kt) uses the same numbers.
/// The sheet hangs from the bottom of its container, so every value here is the sheet's height.
enum EditorChatSheetMetrics {
    /// Faster than this (points per second) a drag is a fling.
    static let flingVelocity: CGFloat = 1000

    /// Collapsed is the grabber, the last reply's first line and the composer (`collapsedHeight`, measured by the view);
    /// half is 50% of the container, raised to `halfFloor` when the sheet's fixed parts and a readable transcript need
    /// more (a small phone, large text) but never above full; full is the container less the top safe area.
    static func height(_ d: EditorChatDetent, container: CGFloat, topInset: CGFloat, collapsedHeight: CGFloat,
                       halfFloor: CGFloat = 0) -> CGFloat {
        switch d {
        case .collapsed: collapsedHeight
        case .half:
            // A short window (a landscape phone): half is `halfFloor` as `shortHalf` gives it, below full.
            isShort(container: container, topInset: topInset) && halfFloor > 0
                ? min(halfFloor, container - topInset)
                : min(max(container * 0.5, halfFloor), container - topInset)
        case .full: container - topInset
        }
    }

    /// Below this much room (container less the top inset) the window is short: a landscape phone, Videos' landscape
    /// arrangement. Every portrait phone has more, so their sheets are unchanged.
    static let shortWindowHeight: CGFloat = 480
    /// A short window's half leaves the transcript about three lines (`shortConversationHeight`), or a third of what
    /// full leaves it when that is less but at least one `line`, so full always shows clearly more.
    static let shortConversationHeight: CGFloat = 66

    /// A short window's half: the fixed parts full shows (grabber, header or the one-line reply row, chip, composer and
    /// the bottom inset) plus the transcript's share. When full itself leaves the transcript less than two lines, half
    /// is full (there is nothing to expand to).
    static func shortHalf(full: CGFloat, fixed: CGFloat, line: CGFloat) -> CGFloat {
        let room = full - fixed
        guard room >= 2 * line else { return full }
        return min(full, fixed + min(max(shortConversationHeight, line), max(line, room / 3)))
    }

    static func isShort(container: CGFloat, topInset: CGFloat) -> Bool { container - topInset < shortWindowHeight }

    /// Where a drag ends. `offsetHeight` is the sheet's height when the finger lifts; `velocity` is the finger's vertical
    /// speed in points per second, positive downward. A fling (|velocity| > 1000) goes one detent from the nearest, up or
    /// down as the finger moves; a slower drag goes to the nearest detent height.
    static func snap(
        offsetHeight: CGFloat, velocity: CGFloat, container: CGFloat, topInset: CGFloat, collapsedHeight: CGFloat,
        halfFloor: CGFloat = 0
    ) -> EditorChatDetent {
        let all = EditorChatDetent.allCases
        let heights = all.map {
            height($0, container: container, topInset: topInset, collapsedHeight: collapsedHeight, halfFloor: halfFloor)
        }
        var nearest = 0
        for i in heights.indices where abs(heights[i] - offsetHeight) < abs(heights[nearest] - offsetHeight) { nearest = i }
        if abs(velocity) > flingVelocity {
            // Up (negative) grows the sheet: collapsed → half → full.
            nearest = min(max(nearest + (velocity < 0 ? 1 : -1), 0), all.count - 1)
        }
        return all[nearest]
    }

    /// The heights a finger moves the sheet between freely; past them it resists.
    static func dragRange(collapsedHeight: CGFloat, room: CGFloat) -> ClosedRange<CGFloat> {
        min(collapsedHeight, room)...room
    }

    /// The sheet's drawn height for a drag that has lifted it to `lifted`. Never taller than `most`, its container above
    /// the keyboard: it grows into a top inset, and not at all where there is none, so it never covers a bar above it.
    static func draggedHeight(_ lifted: CGFloat, collapsedHeight: CGFloat, room: CGFloat, most: CGFloat) -> CGFloat {
        max(0, min(most, SenkoSettle.resisted(lifted, in: dragRange(collapsedHeight: collapsedHeight, room: room))))
    }

    /// The part of the sheet above the keyboard. The sheet rides up with the keyboard, so it is its detent height cut to
    /// the room between the top inset and the keyboard: `min(height, container - keyboard - topInset)`, never below 0.
    /// Its top is therefore never above `topInset`, and a sheet at least as tall as collapsed keeps the collapsed part
    /// (grabber, reply line, composer) whole above the keyboard whenever that room allows it.
    static func visibleHeight(
        _ d: EditorChatDetent, container: CGFloat, topInset: CGFloat, collapsedHeight: CGFloat, keyboard: CGFloat,
        halfFloor: CGFloat = 0
    ) -> CGFloat {
        let room = max(0, container - keyboard - topInset)
        return min(height(d, container: container, topInset: topInset, collapsedHeight: collapsedHeight,
                          halfFloor: halfFloor), room)
    }
}

/// Where the phone sheet's top rests when collapsed (grabber, last reply line, composer), in global coordinates, as the
/// panel last measured it; nil while no sheet shows. An editor whose controls sit low reads it to keep them above the
/// collapsed sheet (Videos' landscape transport).
struct EditorChatCollapsedTopKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() ?? value }
}

/// Where the phone sheet's top rests now, whatever its detent, in global coordinates (a finger's drag doesn't move it); nil
/// while no sheet shows. Photos reads it to fit the picture into what the sheet leaves.
struct EditorChatSheetTopKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() ?? value }
}

/// What the half or full sheet keeps when its height is short (a small phone at accessibility text sizes with the
/// keyboard up), so the composer (field and Send) always stays above the keyboard. The transcript has no minimum and
/// gives its height up first; then the header becomes the one-line row (mark, last reply, size, ✕); then that row goes;
/// the Updated row (with Senko's Undo) and the chip go last.
enum EditorChatShortRoom: Equatable {
    case full, compact, extrasOnly, composerOnly

    /// `header` is the full header alone (without the grabber), as last measured while it showed; `compactRow` the
    /// one-line row's height.
    static func resolve(height: CGFloat, grabber: CGFloat, header: CGFloat, compactRow: CGFloat, extras: CGFloat,
                        composer: CGFloat, composerPadding: CGFloat, bottom: CGFloat) -> EditorChatShortRoom {
        let base = grabber + composer + composerPadding + bottom
        if base + header + extras <= height { return .full }
        if base + compactRow + extras <= height { return .compact }
        if base + extras <= height { return .extrasOnly }
        return .composerOnly
    }

    var showsExtras: Bool { self != .composerOnly }
    var showsCompactRow: Bool { self == .compact }
}

/// Where the panel sits.
/// Senko's first edit of a message collapses the sheet so the user watches the document change. On a phone the keyboard
/// and the collapsed sheet together cover the slide or cells being edited, so the keyboard goes too, unless the user is
/// typing a follow-up (the draft isn't empty); short of room (large text) it always goes, as Send does.
enum EditorChatEditKeyboard {
    static func dismissesOnEdit(shortOfRoom: Bool, draft: String) -> Bool {
        shortOfRoom || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum EditorChatPanelPlacement: Equatable {
    /// The phone's three-detent sheet.
    case sheet
    /// A panel on the trailing edge of an iPad or an unfolded phone.
    case side(width: CGFloat)
    /// The whole of its container (Code's Senko tab and pane): the side panel's content with no detents, grabber, size
    /// button or ✕, and never collapsing by itself. Only a caller's override gives it; `resolve` never does.
    case fill

    /// The side panel's width: 30% of the window, kept to 360…420.
    static func sideWidth(windowWidth: CGFloat) -> CGFloat { min(max(windowWidth * 0.3, 360), 420) }

    /// A side panel when the window is expanded (`WindowMetrics.isExpanded`); the sheet otherwise. Duo's outer display
    /// (`hasSideRail`) is a phone: the sheet, so the document stays in view while Senko edits it (only model and ✕
    /// move, into the rail).
    static func resolve(windowSize: CGSize, idiom: UIUserInterfaceIdiom, hasSideRail: Bool) -> EditorChatPanelPlacement {
        if hasSideRail { return .sheet }
        if WindowMetrics.isExpanded(windowSize: windowSize, idiom: idiom) { return .side(width: sideWidth(windowWidth: windowSize.width)) }
        return .sheet
    }
}
