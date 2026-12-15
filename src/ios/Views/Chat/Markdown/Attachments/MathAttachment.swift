import UIKit

/// A formula inside a chat reply or a table cell: one attachment character in the text.
///
/// The formula is drawn into a picture by `SwiftMathRenderer`. That happens either right when the text system
/// first asks for the size on the main thread, or later through `MathRenderScheduler`, which spreads many
/// formulas over several main-queue turns. Until there is a picture the LaTeX source is shown instead.
/// Spec: `docs/cleanroom/ios/chat-markdown-media-attachments.md`, rules M.
final class MathAttachment: NSTextAttachment {
    let latex: String
    /// A display formula on a line of its own; otherwise it sits inside a line of text.
    let isBlock: Bool
    let theme: SelectableMarkdownTheme

    private(set) var renderedImage: UIImage?
    private(set) var renderedSize: CGSize = .zero
    /// How far the formula's baseline lies above the picture's bottom edge. 0 means the renderer did not say.
    private(set) var renderedBaselineFromBottom: CGFloat = 0
    /// A render asked for through `performRender()` gave nothing. The source text stays.
    private(set) var renderFailed = false

    /// Called at the end of every `performRender()`. Never called from a size request.
    var onLoad: (() -> Void)?
    /// The text system should draw the picture itself (table cells have no view laid over the formula). Looked
    /// at only at the moment a render result comes in.
    var inlineDrawable: Bool = false
    /// The picture was dropped since the host last built a view. The host sets it back to false.
    var needsViewRebuild: Bool = false

    // Process-wide tallies, read by diagnostics and tests.
    nonisolated(unsafe) static var beginCount: Int = 0
    nonisolated(unsafe) static var syncRenderHits: Int = 0
    nonisolated(unsafe) static var offMainSkips: Int = 0

    /// A size request has already tried to render this formula. It is not tried again that way until the
    /// picture is dropped.
    private var triedWhileSizing = false
    /// A render was queued, or one succeeded while sizing. Either way nothing more needs queuing.
    private var renderAskedFor = false

    private enum Waiting {
        static let inlineSize = CGSize(width: 40, height: 20)
        static let blockHeight: CGFloat = 44
    }

    init(latex: String, isBlock: Bool, theme: SelectableMarkdownTheme) {
        self.latex = latex
        self.isBlock = isBlock
        self.theme = theme
        super.init(data: nil, ofType: nil)
        image = ChatMediaParts.blankPixel
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("MathAttachment is never archived") }

    // MARK: Rendering

    func beginRenderingIfNeeded() {
        Self.beginCount += 1
        guard renderedImage == nil, !renderAskedFor else { return }
        renderAskedFor = true
        MathRenderScheduler.shared.enqueue(self)
    }

    /// Renders now and reports through `onLoad`, whatever the outcome and whatever was there before.
    func performRender() {
        if let result = typeset() {
            take(result)
        } else {
            renderFailed = true
        }
        onLoad?()
    }

    /// The picture bakes in the text colour of one appearance. After a light/dark change it has to go.
    func invalidateRenderForInterfaceStyleChange() {
        guard renderedImage != nil else { return }
        renderedImage = nil
        renderedSize = .zero
        renderedBaselineFromBottom = 0
        renderAskedFor = false
        triedWhileSizing = false
        needsViewRebuild = true
        if inlineDrawable { image = nil }
    }

    private func typeset() -> SwiftMathRenderResult? {
        let size = theme.baseFontSize
        return SwiftMathRenderer.render(latex: latex, displayMode: isBlock, fontSize: size)
            ?? SwiftMathRenderer.renderFallback(latex: latex, displayMode: isBlock, fontSize: size)
    }

    private func take(_ result: SwiftMathRenderResult) {
        renderedImage = result.image
        renderedSize = result.size
        renderedBaselineFromBottom = result.baselineFromBottom
        if inlineDrawable { image = result.image }
    }

    // MARK: Size

    /// The font the LaTeX source is shown in while there is no picture.
    private var sourceFont: UIFont {
        // style: exception (Markdown and code: formula text)
        .monospacedSystemFont(ofSize: theme.baseFontSize * 0.85, weight: .regular)
    }

    override func attachmentBounds(
        for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect,
        glyphPosition position: CGPoint, characterIndex charIndex: Int
    ) -> CGRect {
        let line = lineFrag.width
        if renderedImage == nil, !renderFailed, !triedWhileSizing {
            if Thread.isMainThread {
                // Rendering here means the first layout already has the final size, so the text does not jump
                // when the picture arrives a turn later.
                triedWhileSizing = true
                if let result = typeset() {
                    take(result)
                    renderAskedFor = true
                    Self.syncRenderHits += 1
                }
            } else {
                // The renderer needs the main thread. A later request from there gets its chance.
                Self.offMainSkips += 1
            }
        }
        if renderedImage != nil { return pictureBounds(line: line) }
        if renderFailed { return sourceBounds(line: line) }
        if isBlock { return CGRect(x: 0, y: 0, width: line, height: Waiting.blockHeight) }
        return CGRect(origin: .zero, size: Waiting.inlineSize)
    }

    private func pictureBounds(line: CGFloat) -> CGRect {
        let size = renderedSize
        if isBlock { return CGRect(x: 0, y: 0, width: line, height: size.height) }
        let below: CGFloat
        if renderedBaselineFromBottom > 0 {
            below = renderedBaselineFromBottom
        } else {
            // No baseline known: let the picture hang about as far below the line as the text's own descenders.
            // style: exception (Markdown and code: formula text)
            below = min(abs(UIFont.systemFont(ofSize: theme.baseFontSize).descender) + 1, size.height)
        }
        return CGRect(x: 0, y: -below, width: min(size.width, line), height: size.height)
    }

    private func sourceBounds(line: CGFloat) -> CGRect {
        let font = sourceFont
        let text = latex as NSString
        if isBlock {
            let wrapped = text.boundingRect(
                with: CGSize(width: line, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin],
                attributes: [.font: font], context: nil)
            return CGRect(x: 0, y: 0, width: line, height: max(ceil(wrapped.height), Waiting.blockHeight))
        }
        let single = text.size(withAttributes: [.font: font])
        let textHeight = ceil(single.height)
        let height = max(textHeight, Waiting.inlineSize.height)
        let below = abs(font.descender) + max(0, height - textHeight)
        return CGRect(x: 0, y: -below, width: min(ceil(single.width) + 4, line), height: height)
    }

    // MARK: View

    func makeView(width: CGFloat) -> UIView {
        guard let picture = renderedImage else { return sourceView(width: width) }
        let size = renderedSize
        let shown = UIImageView(image: picture)
        shown.contentMode = .scaleAspectFit
        guard isBlock else {
            shown.frame = CGRect(origin: .zero, size: size)
            return shown
        }
        let row = UIView(frame: CGRect(x: 0, y: 0, width: width, height: size.height))
        let pictureWidth = min(size.width, width)
        shown.frame = CGRect(x: (width - pictureWidth) / 2, y: 0, width: pictureWidth, height: size.height)
        row.addSubview(shown)
        return row
    }

    /// The LaTeX source as text, for a formula without a picture. It also makes sure a render is on its way.
    private func sourceView(width: CGFloat) -> UIView {
        if !renderAskedFor { beginRenderingIfNeeded() }
        let label = UILabel()
        label.text = latex
        label.font = sourceFont
        label.textColor = theme.secondaryLabelColor
        label.backgroundColor = .clear
        label.numberOfLines = 0
        label.keepsLeftToRight() // LaTeX reads left to right in every language
        if isBlock {
            label.textAlignment = .center
            let needed = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            label.frame = CGRect(x: 0, y: 0, width: width, height: max(ceil(needed.height), Waiting.blockHeight))
        } else {
            label.sizeToFit()
            label.frame = CGRect(
                x: 0, y: 0, width: min(label.bounds.width, width),
                height: max(label.bounds.height, Waiting.inlineSize.height))
        }
        return label
    }
}
