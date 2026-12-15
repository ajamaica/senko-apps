import SwiftUI

/// `SenkoPopoverMenu`'s metrics.
enum SenkoPopoverMenuMetrics {
    /// The narrowest the menu draws, so short labels still read as a menu (the system menu's width).
    static let minWidth: CGFloat = 220
    /// A row's height: the system menu's 44, so a menu of seven actions still fits the room a popover gets above or
    /// below a clip on a phone (48 rows would push the first and last rows out of it).
    static let rowMinHeight: CGFloat = 44
}

/// An action menu in a popover, for a menu the system `Menu` cannot anchor: a clip's long-press menu over the timeline or
/// the preview, opened from code at the clip. Rows sit on `surface` with 6 above and below them and are at least
/// `SenkoPopoverMenuMetrics.minWidth` wide; put `SenkoPopoverMenuRow`s and `Divider()`s inside, and present it with `.popover`. It stays
/// a popover on a phone (`presentationCompactAdaptation(.popover)`). Android's `SenkoMenu`.
struct SenkoPopoverMenu<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s0) { content() }
            .padding(.vertical, SenkoSpace.s6)
            .frame(minWidth: SenkoPopoverMenuMetrics.minWidth)
            .fixedSize()
            .background(SenkoColor.surface)
            .presentationCompactAdaptation(.popover)
    }
}

/// One row of `SenkoPopoverMenu`: an 18 glyph in a 24 column, 12, then the label in `headline` plain (the system menu's
/// size), at least 44 tall (the system menu's row). `tone` colours glyph and label (`error` for a destructive action, `ember` for an action that
/// asks Senko, whose glyph is the Senko mark); disabled draws `secondary` at 40%.
struct SenkoPopoverMenuRow: View {
    let title: Text
    let symbol: String?
    let tone: SenkoIconTone
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    /// `symbol` nil draws the Senko mark (an action that asks Senko).
    init(_ title: Text, symbol: String?, tone: SenkoIconTone = .ink, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.tone = tone; self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: SenkoSpace.s12) {
                Group {
                    if let symbol {
                        Image(systemName: symbol).senkoIcon(SenkoIconSize.control)
                    } else {
                        SenkoMark.image(size: .control)
                    }
                }
                .frame(width: SenkoIconSize.large)
                .accessibilityHidden(true)
                title.senkoType(.headline, plain: true)
                Spacer(minLength: SenkoSpace.s0)
            }
            .foregroundStyle(enabled ? tone.color : SenkoColor.secondary.opacity(SenkoOpacity.disabled))
            .padding(.horizontal, SenkoSpace.s16)
            .frame(minHeight: SenkoPopoverMenuMetrics.rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
