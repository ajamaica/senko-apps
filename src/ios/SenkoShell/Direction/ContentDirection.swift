import SwiftUI
import UIKit

/// First-strong-character direction detection for user content.
enum ContentDirection {
    /// The direction of the first strongly directional character, or nil when there is none.
    static func of(_ text: String) -> LayoutDirection? {
        for scalar in text.unicodeScalars {
            if let direction = strongDirection(of: scalar) { return direction }
        }
        return nil
    }

    /// `of(_:)` over `range` of `text`, read in place (no substring copy) a chunk of UTF-16 at a time. A lone
    /// surrogate is skipped.
    static func of(_ text: NSString, in range: NSRange) -> LayoutDirection? {
        let end = min(NSMaxRange(range), text.length)
        var location = max(range.location, 0)
        var lead: UInt16?
        var buffer = [unichar](repeating: 0, count: 64)
        while location < end {
            let count = min(buffer.count, end - location)
            buffer.withUnsafeMutableBufferPointer { pointer in
                text.getCharacters(pointer.baseAddress!, range: NSRange(location: location, length: count))
            }
            for unit in buffer[0..<count] {
                if UTF16.isLeadSurrogate(unit) { lead = unit; continue }
                var value = UInt32(unit)
                if UTF16.isTrailSurrogate(unit) {
                    guard let high = lead else { continue }
                    value = 0x10000 + ((UInt32(high) - 0xD800) << 10) + (UInt32(unit) - 0xDC00)
                }
                lead = nil
                if let scalar = Unicode.Scalar(value), let direction = strongDirection(of: scalar) { return direction }
            }
            location += count
        }
        return nil
    }

    private static func strongDirection(of scalar: Unicode.Scalar) -> LayoutDirection? {
        if isStrongRightToLeft(scalar) { return .rightToLeft }
        if isStrongLeftToRight(scalar) { return .leftToRight }
        return nil
    }

    /// For UIKit frame math that lays a row of items out in the reading order of `text` (a chat table's columns):
    /// whether the first item sits on the right. The first strong character's direction, else `fallback`.
    static func startsOnRight(_ text: String, otherwise fallback: LayoutDirection) -> Bool {
        (of(text) ?? fallback) == .rightToLeft
    }

    /// Explicit marks and punctuation that Unicode classes as strong (R, AL or L).
    private static let strongRightToLeftMarks: Set<UInt32> = [
        0x200F, 0x061C, // RLM, ALM
        0x060B, 0x061B, 0x061F, 0x06D4, // Arabic AL punctuation
        0x05BE, 0x05C0, 0x05C3, 0x05F3, 0x05F4, // Hebrew R punctuation
    ]
    private static let strongLeftToRightMarks: Set<UInt32> = [0x200E] // LRM

    // Letter classification outside the RTL blocks is a heuristic: Swift has no public bidi-class API.
    private static func isLetter(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
            return true
        default:
            return false // includes combining marks (bidi NSM), digits, punctuation
        }
    }

    private static func isStrongRightToLeft(_ s: Unicode.Scalar) -> Bool {
        if strongRightToLeftMarks.contains(s.value) { return true }
        switch s.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF:
            return isLetter(s)
        default:
            return false
        }
    }

    private static func isStrongLeftToRight(_ s: Unicode.Scalar) -> Bool {
        if strongLeftToRightMarks.contains(s.value) { return true }
        return isLetter(s) && !isStrongRightToLeft(s)
    }
}

extension View {
    /// For an editable field whose text sets its direction (a search-or-address bar): the text's own direction, else
    /// `fallback` (the surrounding direction). No branch, so the field keeps its identity (and focus) while the user
    /// types; alignment stays the caller's.
    func contentDirection(of text: String, otherwise fallback: LayoutDirection) -> some View {
        environment(\.layoutDirection, ContentDirection.of(text) ?? fallback)
    }

    /// Meant for text or bubble-content leaves: it flips the whole subtree's layout direction.
    /// Aligns and lays out text by its own first strong character; no-op when it has none.
    @ViewBuilder
    func contentDirection(of text: String) -> some View {
        if let direction = ContentDirection.of(text) {
            self.environment(\.layoutDirection, direction)
                .multilineTextAlignment(.leading)
        } else {
            self
        }
    }

    /// User or model text that reads in its own direction, not the app's: message bubbles, chat titles, previews and
    /// search snippets. Each paragraph takes the direction of its own first strong character and aligns to its own
    /// start, so an English paragraph under an Arabic one still reads left-to-right. Frames and stacks inside the
    /// modifier take the direction of the text's first strong character (else the surrounding direction), so a
    /// `.frame(maxWidth: .infinity, alignment: .leading)` applied before it puts the text on its own start edge. No
    /// branch: identity is stable while the text changes (streaming, search-as-you-type).
    func readsInOwnDirection(_ text: String) -> some View {
        modifier(ReadsInOwnDirection(text: text))
    }
}

private struct ReadsInOwnDirection: ViewModifier {
    @Environment(\.layoutDirection) private var direction
    let text: String

    func body(content: Content) -> some View {
        content
            .writingDirection(strategy: .contentBased)
            .multilineTextAlignment(strategy: .writingDirectionBased)
            .environment(\.layoutDirection, ContentDirection.of(text) ?? direction)
    }
}

/// Several paragraphs of user text (a chat bubble): each reads in its own direction and sits on its own start edge, in
/// a box as wide as the widest. A single `Text` with `readsInOwnDirection` takes one base direction for all of its
/// paragraphs, the first strong character's: an English paragraph under an Arabic one read right to left, its full
/// stop on the left (RTL tour, 2026-11-09). A paragraph with no strong character continues the one before it, as
/// `alignParagraphsToContent` does; before the first strong one it takes the surrounding direction. Blank lines keep
/// their height. Style it like a `Text` (`.font`, `.foregroundStyle`); it reads as one accessibility element.
struct OwnDirectionParagraphs: View {
    let text: String
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        let parts = Self.paragraphs(text, otherwise: direction)
        ParagraphStack(atLeading: parts.map { $0.direction == direction }) {
            ForEach(parts.indices, id: \.self) { index in
                Text(verbatim: parts[index].text.isEmpty ? "\u{200B}" : parts[index].text)
                    .multilineTextAlignment(.leading)
                    .environment(\.layoutDirection, parts[index].direction)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
    }

    /// Each line-separated paragraph with the direction it reads in.
    static func paragraphs(_ text: String, otherwise fallback: LayoutDirection) -> [(text: String, direction: LayoutDirection)] {
        var inherited: LayoutDirection?
        return text.components(separatedBy: "\n").map { paragraph in
            inherited = ContentDirection.of(paragraph) ?? inherited
            return (paragraph, inherited ?? fallback)
        }
    }
}

/// Stacks paragraphs top to bottom, each at the leading or the trailing edge. SwiftUI mirrors a `Layout`'s placements
/// in right-to-left, so "leading" is the surrounding direction's start.
private struct ParagraphStack: Layout {
    let atLeading: [Bool]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) }
        return CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            let leading = index < atLeading.count ? atLeading[index] : true
            view.place(at: CGPoint(x: leading ? bounds.minX : bounds.maxX - size.width, y: y), proposal: ProposedViewSize(size))
            y += size.height
        }
    }
}

extension NSString {
    /// The first strong direction of the nearest paragraph that ends at or before `location` and has one, scanning
    /// back paragraph by paragraph from there (never the whole text unless every paragraph before is neutral).
    func strongDirection(before location: Int) -> LayoutDirection? {
        var end = min(max(location, 0), length)
        while end > 0 {
            let paragraph = paragraphRange(for: NSRange(location: end - 1, length: 0))
            if let direction = ContentDirection.of(self, in: paragraph) { return direction }
            end = paragraph.location
        }
        return nil
    }
}

extension NSAttributedString {
    /// The direction `alignParagraphsToContent(otherwise:)` gives the paragraph at `location` (which may be the empty
    /// paragraph after a trailing line break): its own first strong character's, else the nearest earlier paragraph's
    /// that has one, else `fallback`. The composer's caret on an empty line uses it. Reads only that paragraph and,
    /// when it is neutral, back to the nearest strong one.
    func paragraphDirection(at location: Int, otherwise fallback: LayoutDirection) -> LayoutDirection {
        let text = string as NSString
        let target = min(max(location, 0), text.length)
        let paragraph = text.paragraphRange(for: NSRange(location: target, length: 0))
        if target < NSMaxRange(paragraph), let own = ContentDirection.of(text, in: paragraph) { return own }
        let before = target < NSMaxRange(paragraph) ? paragraph.location : target
        return text.strongDirection(before: before) ?? fallback
    }
}

extension NSMutableAttributedString {
    /// The TextKit half of `readsInOwnDirection(_:)`, for text that UIKit lays out (chat replies, the composer). TextKit
    /// resolves a `.natural` paragraph's glyph order from its content but aligns it by the system language, not by its
    /// content or the view's direction (ContentWritingDirectionTests). So each paragraph gets an explicit base writing
    /// direction and the matching start alignment: its first strong character's. A paragraph with none (numbers, emoji,
    /// attachments, a blank line) continues the nearest earlier paragraph's direction, so it doesn't jump sides inside
    /// an Arabic reply; `fallback` (the app direction) applies only before the first strong paragraph. Only paragraph
    /// styles change; existing indents and spacing are kept.
    func alignParagraphsToContent(otherwise fallback: LayoutDirection) {
        alignParagraphsToContent(in: NSRange(location: 0, length: length), otherwise: fallback)
    }

    /// `alignParagraphsToContent(otherwise:)` for an edit: only the paragraphs `range` touches (including the one its
    /// end falls in, which a line break may have just split off), then the neutral paragraphs after them, which
    /// inherit from them, up to the next strong one. The inherited direction comes from the nearest strong paragraph
    /// before the range. The composer runs it on every keystroke, so its cost follows the edit, not the text.
    func alignParagraphsToContent(in range: NSRange, otherwise fallback: LayoutDirection) {
        guard length > 0 else { return }
        let text = string as NSString
        let start = min(max(range.location, 0), length - 1)
        let editEnd = min(max(NSMaxRange(range), start), length)
        var location = text.paragraphRange(for: NSRange(location: start, length: 0)).location
        var inherited = text.strongDirection(before: location)
        while location < length {
            let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
            let own = ContentDirection.of(text, in: paragraph)
            // Past the edit, a strong paragraph's direction is its own, and so is everything after it.
            if paragraph.location > editEnd, own != nil { break }
            inherited = own ?? inherited
            let current = attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle
            let style = NSParagraphStyle.style(current, readingIn: inherited ?? fallback)
            if style !== current { addAttribute(.paragraphStyle, value: style, range: paragraph) }
            location = NSMaxRange(paragraph)
        }
    }
}

extension NSParagraphStyle {
    /// `base` (or a default style) with the base writing direction and start alignment of `direction`; `base` itself
    /// when it already has them.
    static func style(_ base: NSParagraphStyle?, readingIn direction: LayoutDirection) -> NSParagraphStyle {
        let writing: NSWritingDirection = direction == .rightToLeft ? .rightToLeft : .leftToRight
        let alignment: NSTextAlignment = direction == .rightToLeft ? .right : .left
        if let base, base.baseWritingDirection == writing, base.alignment == alignment { return base }
        let style = (base?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        style.baseWritingDirection = writing
        style.alignment = alignment
        return style
    }
}

extension LayoutDirection {
    /// A UIKit view's resolved direction (`effectiveUserInterfaceLayoutDirection`) as a SwiftUI one.
    init(_ direction: UIUserInterfaceLayoutDirection) {
        self = direction == .rightToLeft ? .rightToLeft : .leftToRight
    }
}

extension NSWritingDirection {
    /// Whether a paragraph with this base direction starts on the right; `.natural` follows `fallback`.
    func startsOnRight(otherwise fallback: UIUserInterfaceLayoutDirection) -> Bool {
        switch self {
        case .rightToLeft: return true
        case .leftToRight: return false
        default: return fallback == .rightToLeft
        }
    }
}

extension CGRect {
    /// A rect laid out from the start edge of a `width`-wide box (x measured from the left) placed for a run that
    /// starts on the right: mirrored across the box, else as is. For chrome drawn beside text, such as a quote bar.
    func fromStartEdge(width: CGFloat, startsOnRight: Bool) -> CGRect {
        startsOnRight ? CGRect(x: width - maxX, y: minY, width: self.width, height: height) : self
    }
}
