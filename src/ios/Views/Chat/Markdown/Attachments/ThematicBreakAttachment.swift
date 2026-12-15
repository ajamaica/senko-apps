import UIKit

final class ThematicBreakAttachment: NSTextAttachment {
    let theme: SelectableMarkdownTheme

    // The observed attachment payload is shared across themes and instances.
    private static let attachmentPixel = UIGraphicsImageRenderer(
        size: CGSize(width: 1, height: 1)
    ).image { _ in }

    init(theme: SelectableMarkdownTheme) {
        self.theme = theme
        super.init(data: nil, ofType: nil)
        // A transparent point reserves an attachment payload for TextKit hosting.
        image = Self.attachmentPixel
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Create a thematic break with its theme")
    }

    static let verticalMargin: CGFloat = 0

    override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect, glyphPosition position: CGPoint, characterIndex charIndex: Int) -> CGRect {
        CGRect(origin: .zero, size: CGSize(width: lineFrag.width, height: 1))
    }

    func makeView(width: CGFloat) -> UIView {
        let extent = CGRect(x: 0, y: 0, width: width, height: 1)
        let host = UIView(frame: extent)
        let separator = UIView(frame: extent)
        separator.backgroundColor = theme.secondaryLabelColor.withAlphaComponent(0.3)
        host.addSubview(separator)
        return host
    }
}
