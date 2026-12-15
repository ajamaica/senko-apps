import SwiftUI
import UIKit

/// The platter a long press lifts: the whole text, sized to fit it. Also shown
/// by the assistant reply menu. The fill is opaque because cells are clear:
/// without it the platter would show the messages behind it.
// style: exception (Chat content: the message shown above its context menu)
struct MessageContextMenuPreview: View {
    let text: String

    @ObservedObject private var fontSettings = FontSettings.shared
    @Environment(\.windowSize) private var windowSize

    private static let padding: CGFloat = 16
    private static let widthRange: ClosedRange<CGFloat> = 60...360
    private static let heightFraction: CGFloat = 0.55
    // style: exception (Chat content: the message shown above its context menu)
    private static let shape = RoundedRectangle(cornerRadius: 18, style: .circular)

    /// Measured here rather than reported back from layout, so the platter
    /// never opens at the caps and then jumps.
    static func cardSize(text: String, fontSize: CGFloat, windowHeight: CGFloat) -> CGSize {
        // style: exception (Chat content: the message shown above its context menu)
        let attributed = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: fontSize)])
        func measure(width: CGFloat) -> CGSize {
            attributed.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                    options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).size
        }
        // Unwrapped, so text that has to wrap takes the whole width rather
        // than the width of its longest wrapped line.
        let natural = ceil(measure(width: .greatestFiniteMagnitude).width) + 1 + padding * 2
        let width = min(max(natural, widthRange.lowerBound), widthRange.upperBound)
        let height = ceil(measure(width: width - padding * 2).height) + 1 + padding * 2
        return CGSize(width: width, height: min(height, windowHeight * heightFraction))
    }

    /// The text as the bubble shows it: each paragraph in its own direction (`OwnDirectionParagraphs`), the block on
    /// the start edge of its first strong paragraph. `cardSize` measures the same text as one string; the paragraph
    /// split doesn't change its height (a blank line keeps one line's height).
    static func content(_ shown: String, fontSize: CGFloat) -> some View {
        OwnDirectionParagraphs(text: shown)
            // style: exception (Chat content: the message shown above its context menu)
            .font(.system(size: fontSize))
            .foregroundStyle(ChatColors.primaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .readsInOwnDirection(shown)
    }

    var body: some View {
        let shown = text.isEmpty ? " " : text
        let fontSize = fontSettings.scaledMessage(16.5)
        let size = Self.cardSize(text: shown, fontSize: fontSize, windowHeight: windowSize.orKeyWindowSize.height)
        ScrollView {
            Self.content(shown, fontSize: fontSize)
                .padding(Self.padding)
        }
        .frame(width: size.width, height: size.height)
        .background(ChatColors.userBubble, in: Self.shape)
        // style: exception (Chat content: the message shown above its context menu)
        .overlay(Self.shape.strokeBorder(ChatColors.toolBorder, lineWidth: 1).allowsHitTesting(false))
        .clipShape(Self.shape)
    }
}
