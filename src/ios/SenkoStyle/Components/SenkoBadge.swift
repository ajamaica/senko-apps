import SwiftUI

/// A status badge: a capsule, 8 by 3 padding, with the tone at 15% behind a `caption` emphasis label in the tone. One
/// line by design: keep badge text to a word or two.
///
/// The count form (`SenkoBadge(count:)`) is a filled `error` capsule, at least 18 pt tall and wide, with the count in
/// `micro` emphasis `onError` monospaced digits: a number of new things on a control's corner (the chat's downloads).
/// It rolls to a new number.
///
/// `systemImage` adds a 12 (`small`) glyph in the tone before the label, 4 apart, for a badge whose direction the glyph
/// carries (Code's commits to push ↑ and to pull ↓); the badge reads as one item.
struct SenkoBadge: View {
    enum Tone { case success, warning, ember, error, neutral }

    let text: Text
    let tone: Tone
    private var systemImage: String?
    /// The filled count form.
    private let filled: Bool
    /// The count form's number, which it draws so that a change can roll; nil for the labelled forms.
    private let count: Int?
    /// The count form's least side.
    static let countMinSide: CGFloat = SenkoIconSize.control

    /// `monospacedDigits`: figures that must not shift as they change (a measured time).
    init(_ text: LocalizedStringKey, tone: Tone, monospacedDigits: Bool = false, systemImage: String? = nil) {
        self.text = monospacedDigits ? Text(text).monospacedDigit() : Text(text); self.tone = tone; filled = false; count = nil
        self.systemImage = systemImage
    }

    /// A status that is already localized or is the data's own word (a card's status line), shown as written.
    init(verbatim text: String, tone: Tone) {
        self.text = Text(verbatim: text); self.tone = tone; filled = false; count = nil
    }

    /// The filled count form: `count` in the locale's digits on a filled `error` capsule.
    init(count: Int) { self.text = Text(count, format: .number); self.tone = .error; filled = true; self.count = count }

    private var color: Color {
        switch tone {
        case .success: SenkoColor.success
        case .warning: SenkoColor.warning
        case .ember: SenkoColor.ember
        case .error: SenkoColor.error
        case .neutral: SenkoColor.secondary
        }
    }

    var body: some View {
        if filled, let count {
            SenkoRollingCount(count).senkoType(.micro, emphasis: true).foregroundStyle(SenkoColor.onError).lineLimit(1)
                .padding(.horizontal, SenkoSpace.s4)
                .frame(minWidth: Self.countMinSide, minHeight: Self.countMinSide)
                // A digit on its way out is not drawn outside the capsule.
                .clipShape(Capsule())
                .background(Capsule().fill(SenkoColor.error))
        } else {
            HStack(spacing: SenkoSpace.s4) {
                if let systemImage {
                    Image(systemName: systemImage).senkoIcon(SenkoIconSize.small, weight: .medium).accessibilityHidden(true)
                }
                text.senkoType(.caption, emphasis: true).lineLimit(1)
            }
            .foregroundStyle(color)
            .padding(.horizontal, SenkoSpace.s8).padding(.vertical, SenkoSpace.s0 + 3)
            .background(Capsule().fill(color.opacity(SenkoOpacity.toneFill)))
            .accessibilityElement(children: .combine)
        }
    }
}
