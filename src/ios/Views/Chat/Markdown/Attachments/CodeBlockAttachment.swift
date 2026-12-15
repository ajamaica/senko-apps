import UIKit

final class CodeBlockAttachment: NSTextAttachment {
    var code: String
    let language: String?
    let theme: SelectableMarkdownTheme
    let quoteDepth: Int
    var blockIndex: Int = 0
    let contentFingerprint: Int

    var leftInset: CGFloat { CGFloat(quoteDepth) * 13 }

    init(
        code: String, language: String?, theme: SelectableMarkdownTheme, quoteDepth: Int = 0,
        contentFingerprint: Int = 0
    ) {
        self.code = code
        self.language = language
        self.theme = theme
        self.quoteDepth = quoteDepth
        self.contentFingerprint = contentFingerprint
        super.init(data: nil, ofType: nil)
        image = Self.placeholder
    }

    /// One transparent point shared by every code block; streaming creates an attachment per chunk.
    private static let placeholder = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Code attachments require their content and theme") }

    static let topMargin: CGFloat = 6
    static let bottomMargin: CGFloat = 4
    static var copyTapHandlerKey: UInt8 = 0

    final class CodeCopyTapHandler: NSObject {
        private let callback: () -> Void
        init(perform: @escaping () -> Void) { callback = perform }
        @objc func handleTap() { callback() }
    }

    final class CopyDebounce {
        var last = Date.distantPast
    }

    private var textOrigin: CGFloat { language?.isEmpty == false ? 28 : 12 }

    /// TextKit asks for the bounds on every layout pass; laying the code out again each time is main-thread work.
    private var knownTextHeight: (code: String, height: CGFloat)?

    private func textHeight() -> CGFloat {
        if let knownTextHeight, knownTextHeight.code == code { return knownTextHeight.height }
        let height = measuredSize(textView()).height
        knownTextHeight = (code, height)
        return height
    }

    private func contents() -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        paragraph.lineBreakMode = .byClipping
        return NSAttributedString(
            string: code,
            attributes: [
                .font: theme.codeBlockFont,
                .foregroundColor: theme.codeBlockTextColor,
                .paragraphStyle: paragraph,
            ])
    }

    private func textView() -> UITextView {
        let text = UITextView()
        text.backgroundColor = .clear
        text.isEditable = false
        text.isSelectable = true
        text.isScrollEnabled = false
        text.clipsToBounds = false
        text.textContainerInset = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        text.textContainer.lineFragmentPadding = 0
        text.textContainer.lineBreakMode = .byClipping
        text.attributedText = contents()
        return text
    }

    private func measuredSize(_ text: UITextView) -> CGSize {
        text.sizeThatFits(CGSize(width: 1_000_000, height: 1_000_000))
    }

    private func cardHeight(_ textHeight: CGFloat) -> CGFloat {
        textOrigin + min(textHeight + 12, 400 - textOrigin)
    }

    override func attachmentBounds(
        for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect,
        glyphPosition position: CGPoint, characterIndex charIndex: Int
    ) -> CGRect {
        let height = cardHeight(textHeight())
        return CGRect(x: 0, y: 0, width: lineFrag.width, height: Self.topMargin + height + Self.bottomMargin)
    }

    func makeView(width: CGFloat) -> UIView {
        let text = textView()
        text.frame = CGRect(origin: .zero, size: measuredSize(text))
        let height = cardHeight(text.bounds.height)
        let cardWidth = width - leftInset
        let wrapper = UIView(
            frame: CGRect(x: 0, y: 0, width: width, height: Self.topMargin + height + Self.bottomMargin))
        wrapper.backgroundColor = .clear
        let card = UIView()
        card.frame = CGRect(x: leftInset, y: Self.topMargin, width: cardWidth, height: height)
        card.backgroundColor = theme.codeBlockBackground
        card.layer.cornerRadius = theme.codeBlockCornerRadius
        card.clipsToBounds = true
        wrapper.addSubview(card)
        if let language, !language.isEmpty {
            let label = UILabel()
            label.frame = CGRect(x: 12, y: 8, width: cardWidth - 60, height: 16)
            label.text = language.lowercased()
            // style: exception (Markdown and code: the code block header)
            label.font = .systemFont(ofSize: 11, weight: .medium)
            // style: exception (Markdown and code: the code block header)
            label.textColor = UIColor.white.withAlphaComponent(0.4)
            card.addSubview(label)
        }
        let scroll = UIScrollView()
        scroll.frame = CGRect(
            x: 0, y: textOrigin, width: cardWidth, height: min(text.bounds.height + 12, 400 - textOrigin))
        scroll.alwaysBounceHorizontal = true
        scroll.alwaysBounceVertical = true
        scroll.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 12, right: 0)
        scroll.addSubview(text)
        scroll.contentSize = text.bounds.size
        scroll.contentOffset = CGPoint(x: 0, y: max(0, text.bounds.height - scroll.bounds.height))
        card.addSubview(scroll)
        scroll.keepsLeftToRight() // code reads left to right in every language
        let button = UIButton(type: .system)
        button.frame = CGRect(x: cardWidth - 44, y: 0, width: 44, height: 44)
        let icon = UIImage.SymbolConfiguration(pointSize: 9, weight: .medium)
        let restingImage = UIImage(systemName: "doc.on.doc", withConfiguration: icon)
        button.setImage(restingImage, for: .normal)
        // style: exception (Markdown and code: the code block header)
        button.tintColor = UIColor.white.withAlphaComponent(0.5)
        let debounce = CopyDebounce()
        let handler = CodeCopyTapHandler { [weak text, weak button] in
            guard let text, let button else { return }
            let now = Date()
            guard now.timeIntervalSince(debounce.last) >= 0.3 else { return }
            debounce.last = now
            UIPasteboard.general.string = text.text
            button.setImage(UIImage(systemName: "checkmark", withConfiguration: icon), for: .normal)
            // style: exception (Markdown and code: the code block header)
            button.tintColor = .systemGreen
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak button] in
                button?.setImage(restingImage, for: .normal)
                // style: exception (Markdown and code: the code block header)
                button?.tintColor = UIColor.white.withAlphaComponent(0.5)
            }
        }
        objc_setAssociatedObject(button, &Self.copyTapHandlerKey, handler, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        button.addTarget(handler, action: #selector(CodeCopyTapHandler.handleTap), for: .touchUpInside)
        let tap = UITapGestureRecognizer(target: handler, action: #selector(CodeCopyTapHandler.handleTap))
        // The control event stays alive beside the gesture; the debounce absorbs the second call.
        tap.cancelsTouchesInView = false
        button.addGestureRecognizer(tap)
        card.addSubview(button)
        return wrapper
    }

    func updateExistingView(_ wrapper: UIView) {
        guard let card = wrapper.subviews.first,
            let scroll = card.subviews.compactMap({ $0 as? UIScrollView }).first,
            let text = scroll.subviews.compactMap({ $0 as? UITextView }).first,
            !card.subviews.compactMap({ $0 as? UIButton }).isEmpty
        else { return }
        let oldOffset = scroll.contentOffset
        text.attributedText = contents()
        text.frame = CGRect(origin: .zero, size: measuredSize(text))
        text.selectedRange = NSRange(location: (code as NSString).length, length: 0)
        let viewport = min(text.bounds.height + 12, 400 - textOrigin)
        scroll.contentSize = text.bounds.size
        scroll.contentOffset = CGPoint(
            x: min(max(oldOffset.x, 0), max(0, text.bounds.width - scroll.bounds.width)),
            y: max(0, text.bounds.height - viewport))
        let scrollFrame = CGRect(x: 0, y: textOrigin, width: scroll.bounds.width, height: viewport)
        let grows = textOrigin + viewport > card.frame.height + 0.5
        // The caller reads the wrapper height at once to place the attachment, so only the
        // visible card and its scroll area ease taller while code streams in.
        wrapper.frame.size.height = Self.topMargin + textOrigin + viewport + Self.bottomMargin
        let resize = {
            scroll.frame = scrollFrame
            card.frame.size.height = self.textOrigin + viewport
        }
        if grows {
            SenkoMotion.animate(.standard, options: [.allowUserInteraction, .beginFromCurrentState], animations: resize)
        } else {
            resize()
        }
    }
}
