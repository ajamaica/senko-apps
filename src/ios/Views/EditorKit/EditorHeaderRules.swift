import SwiftUI
import UIKit

/// One trailing item of an editor's header capsule (Photos and Videos).
enum EditorHeaderItem: Hashable, Sendable { case undo, redo, ask, share, more }

/// The editors' header rules (Photos' P4 fix round 1, spec §4.1), pure so they are unit-tested.
///
/// Done leads; one capsule trails with the editor's items (Undo, Redo, Ask Senko, Share, ⋯) as 44pt buttons side by
/// side (no gaps), padded `pillInset` each side. Every item stays in the bar from `redoMinWidth(itemCount:)` up;
/// narrower (Slide Over), Redo moves into ⋯. Share never folds. Done shows its label when it fits beside the capsule
/// (`doneShowsLabel`), else only its checkmark.
///
/// Measured on iOS 27 (FITREPORT and screenshots, P4 fix round 1). Widths are the bar's glass capsules, not the
/// buttons' frames: when the trailing capsule doesn't fit, iOS folds it whole into its own overflow ⋯, so the rule
/// keeps a gap.
enum EditorHeaderRules {
    /// The bar's side margins (each side): the capsules start and end 16pt from the window's edges.
    static let margin: CGFloat = 16
    /// The least room kept between Done's capsule and the trailing one. Measured: a 10pt gap folds the trailing capsule
    /// into the overflow; 25.5pt (French at 440) and 35pt (375) hold.
    static let gap: CGFloat = 24
    /// One trailing button's frame; the bar pads each by 2pt, so side by side each takes `slot`.
    static let button: CGFloat = 44
    static let slot: CGFloat = 48
    /// The trailing HStack's padding on each side (`pillInset`) plus the capsule's own 4pt.
    static let pillInset: CGFloat = 4
    static let pillCapsulePadding: CGFloat = 4
    /// Done's capsule beyond its label: the checkmark, the 6pt spacing, its padding and the capsule. Measured: "Done"
    /// (41.6pt) gives a 104pt capsule.
    static let doneChrome: CGFloat = 62.4
    /// Done with only its checkmark: a 32pt glyph box (a 44pt target) in a 52pt capsule.
    static let doneIconGlyph: CGFloat = 32
    static let doneIconWidth: CGFloat = 52
    /// The longest title a rename keeps.
    static let titleLimit = 80

    /// The width the header's bar lays its items out in: the window's less its leading and trailing safe-area insets (the
    /// bar keeps its capsules inside them, so a folded Duo's or a landscape notch's insets are room the items don't have).
    static func headerWidth(window: CGFloat, leading: CGFloat, trailing: CGFloat) -> CGFloat {
        max(0, window - max(0, leading) - max(0, trailing))
    }

    /// The trailing capsule's width for `count` items.
    static func pillWidth(_ count: Int) -> CGFloat {
        CGFloat(count) * slot + 2 * (pillInset + pillCapsulePadding)
    }

    /// Narrower than this, Redo moves into ⋯: Done's checkmark, the gap and all `itemCount` items (Photos' five: 364pt).
    static func redoMinWidth(itemCount: Int) -> CGFloat {
        2 * margin + doneIconWidth + gap + pillWidth(itemCount)
    }

    /// The items the bar shows at this width: all of them from `redoMinWidth`, else all but Redo. Share never folds.
    static func items(_ all: [EditorHeaderItem], width: CGFloat) -> [EditorHeaderItem] {
        width >= redoMinWidth(itemCount: all.count) ? all : all.filter { $0 != .redo }
    }

    /// Whether Done shows its label (`labelWidth`: the localized word in the bar's font, `doneLabelWidth`) at this width
    /// with a capsule of `itemCount` items (Redo included; it folds below `redoMinWidth`): margins + labelled Done + gap
    /// + capsule ≤ width.
    static func doneShowsLabel(width: CGFloat, labelWidth: CGFloat, itemCount: Int) -> Bool {
        let shown = width >= redoMinWidth(itemCount: itemCount) ? itemCount : max(0, itemCount - 1)
        return 2 * margin + labelWidth + doneChrome + gap + pillWidth(shown) <= width
    }

    /// The localized "Done" as the bar draws it (body, semibold).
    @MainActor static func doneLabelWidth(_ text: String = AppLocalized("Done")) -> CGFloat {
        // style: exception (System alerts, menus and lists: the system bar draws Done in the system font; the shared header table pins this measure)
        let base = UIFont.preferredFont(forTextStyle: .body)
        // style: exception (System alerts, menus and lists: the system bar draws Done in the system font; the shared header table pins this measure)
        let font = UIFont.systemFont(ofSize: base.pointSize, weight: .semibold)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Exact copy: `Saved`, `Editing…`, `Not saved`. English source of `saveState`.
    static func saveStateText(busy: Bool, saved: Bool, failed: Bool) -> String {
        if failed { return "Not saved" }
        return busy || !saved ? "Editing…" : "Saved"
    }

    static func saveState(busy: Bool, saved: Bool, failed: Bool) -> LocalizedStringKey {
        LocalizedStringKey(saveStateText(busy: busy, saved: saved, failed: failed))
    }

    /// The trimmed title cut to `limit` characters (none when nil), or nil when nothing is left to name the document.
    static func validTitle(_ raw: String, limit: Int? = titleLimit) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let limit else { return trimmed }
        return String(trimmed.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
