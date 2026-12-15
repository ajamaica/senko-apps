import UIKit
import XCTest
@testable import Senko

/// Contract for the math attachment, written against
/// `docs/cleanroom/ios/chat-markdown-media-attachments.md`. Test names carry the rule ids (M…) of that spec.
/// `MathAttachmentContractTests` replays a recorded corpus of the same class; these tests state the rules one by
/// one. Formulas are measured with a 16 pt base font.
@MainActor
final class ChatMarkdownMathContractTests: XCTestCase {
    private let theme = SelectableMarkdownTheme(baseFontSize: 16)
    /// No renderer accepts a font this large, so every formula with this theme fails to render.
    private let unusable = SelectableMarkdownTheme(baseFontSize: 600)
    private var savedCounters: [Int] = []

    override func setUp() async throws {
        savedCounters = [MathAttachment.beginCount, MathAttachment.syncRenderHits, MathAttachment.offMainSkips]
    }

    override func tearDown() async throws {
        MathAttachment.beginCount = savedCounters[0]
        MathAttachment.syncRenderHits = savedCounters[1]
        MathAttachment.offMainSkips = savedCounters[2]
    }

    // MARK: Helpers

    private func inline(_ latex: String = "x^2") -> MathAttachment {
        MathAttachment(latex: latex, isBlock: false, theme: theme)
    }

    private func block(_ latex: String = "\\frac{a}{b}") -> MathAttachment {
        MathAttachment(latex: latex, isBlock: true, theme: theme)
    }

    private func bounds(_ attachment: MathAttachment, _ width: CGFloat = 330) -> CGRect {
        MediaFixtures.bounds(attachment, width)
    }

    private final class Carrier: @unchecked Sendable {
        let attachment: MathAttachment
        var result = CGRect.null
        init(_ attachment: MathAttachment) { self.attachment = attachment }
    }

    /// The reserved size as asked from a thread that is not the main thread.
    private func boundsOffMain(_ attachment: MathAttachment, _ width: CGFloat = 330) -> CGRect {
        let carrier = Carrier(attachment)
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            carrier.result = carrier.attachment.attachmentBounds(
                for: nil, proposedLineFragment: CGRect(x: 0, y: 0, width: width, height: 50),
                glyphPosition: .zero, characterIndex: 0)
            done.signal()
        }
        done.wait()
        return carrier.result
    }

    private func watch(_ attachment: MathAttachment) -> LoadLog {
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        return log
    }

    // MARK: M1–M6 The object and its reserved size

    func testM1_NewAttachmentHoldsItsInputsAndNothingRendered() {
        let attachment = inline()
        XCTAssertEqual(attachment.latex, "x^2")
        XCTAssertFalse(attachment.isBlock)
        XCTAssertEqual(attachment.theme.baseFontSize, 16)
        XCTAssertNil(attachment.renderedImage)
        XCTAssertEqual(attachment.renderedSize, .zero)
        XCTAssertEqual(attachment.renderedBaselineFromBottom, 0)
        XCTAssertFalse(attachment.renderFailed)
        XCTAssertFalse(attachment.inlineDrawable)
        XCTAssertFalse(attachment.needsViewRebuild)
        XCTAssertNil(attachment.onLoad)
        XCTAssertEqual(attachment.image?.size, CGSize(width: 1, height: 1))
        XCTAssertTrue(block().isBlock)
        XCTAssertTrue((attachment as NSTextAttachment) is any AttachmentViewProviding)
        XCTAssertFalse((attachment as NSTextAttachment) is any ChatScopedAttachment)
    }

    func testM2_AskedOffTheMainThreadAnUnrenderedFormulaReservesThePlaceholder() {
        let small = inline()
        let display = block()
        MathAttachment.offMainSkips = 0
        XCTAssertEqual(boundsOffMain(small, 330), CGRect(x: 0, y: 0, width: 40, height: 20))
        XCTAssertEqual(boundsOffMain(small, 10), CGRect(x: 0, y: 0, width: 40, height: 20), "not narrowed to the line")
        XCTAssertEqual(boundsOffMain(display, 330), CGRect(x: 0, y: 0, width: 330, height: 44))
        XCTAssertNil(small.renderedImage)
        XCTAssertNil(display.renderedImage)
        XCTAssertEqual(MathAttachment.offMainSkips, 3, "each such request is counted")
    }

    func testM3_FirstSizeRequestOnMainRendersBeforeAnsweringAndCallsNothing() {
        let attachment = inline()
        let log = watch(attachment)
        MathAttachment.syncRenderHits = 0
        MathAttachment.beginCount = 0
        let first = bounds(attachment)
        let picture = try? XCTUnwrap(attachment.renderedImage)
        XCTAssertEqual(MathAttachment.syncRenderHits, 1)
        XCTAssertEqual(attachment.renderedSize, picture?.size)
        XCTAssertGreaterThan(attachment.renderedBaselineFromBottom, 0)
        XCTAssertEqual(first, CGRect(x: 0, y: -attachment.renderedBaselineFromBottom,
                                     width: attachment.renderedSize.width, height: attachment.renderedSize.height))
        XCTAssertEqual(bounds(attachment), first)
        XCTAssertEqual(MathAttachment.syncRenderHits, 1, "rendered once")
        XCTAssertTrue(attachment.renderedImage === picture)

        // The formula counts as attempted: asking for a render queues nothing.
        attachment.beginRenderingIfNeeded()
        MediaFixtures.spin(0.2)
        XCTAssertEqual(log.count, 0, "onLoad is for renders that finish later, not for this one")
        XCTAssertEqual(MathAttachment.beginCount, 1, "every call is counted, whatever it does")
        XCTAssertEqual(attachment.image?.size, CGSize(width: 1, height: 1), "the text system still draws nothing itself")
    }

    func testM4_InlineFormulaSitsOnTheBaselineAndIsNoWiderThanTheLine() {
        let attachment = inline()
        let wide = bounds(attachment, 330)
        XCTAssertEqual(wide.origin.x, 0)
        XCTAssertEqual(wide.origin.y, -attachment.renderedBaselineFromBottom)
        XCTAssertEqual(wide.size, attachment.renderedSize)
        XCTAssertEqual(attachment.renderedSize, CGSize(width: 19, height: 14))
        XCTAssertEqual(attachment.renderedBaselineFromBottom, 0.4544, accuracy: 0.001)
        XCTAssertEqual(wide, CGRect(x: 0, y: -attachment.renderedBaselineFromBottom, width: 19, height: 14))
        let narrow = bounds(attachment, 10)
        XCTAssertEqual(narrow, CGRect(x: 0, y: -attachment.renderedBaselineFromBottom, width: 10,
                                      height: attachment.renderedSize.height),
                       "the width is cut to the line; the height is not scaled with it")
    }

    func testM5_DisplayFormulaReservesTheWholeLineAndItsOwnHeight() {
        let attachment = block()
        let wide = bounds(attachment, 330)
        XCTAssertNotNil(attachment.renderedImage)
        XCTAssertEqual(wide, CGRect(x: 0, y: 0, width: 330, height: attachment.renderedSize.height))
        XCTAssertEqual(bounds(attachment, 5), CGRect(x: 0, y: 0, width: 5, height: attachment.renderedSize.height))
        XCTAssertEqual(bounds(attachment, 5000), CGRect(x: 0, y: 0, width: 5000, height: attachment.renderedSize.height))
        XCTAssertEqual(attachment.renderedSize, CGSize(width: 13, height: 30))
        XCTAssertEqual(wide, CGRect(x: 0, y: 0, width: 330, height: 30))
    }

    func testM6_FormulaDrawnByTheSimpleRendererSitsOneDescenderAndAPointBelowTheBaseline() {
        let attachment = inline("中文")
        let rect = bounds(attachment)
        XCTAssertNotNil(attachment.renderedImage, "what the first renderer declines the second one draws")
        XCTAssertEqual(attachment.renderedBaselineFromBottom, 0, "its baseline is not known")
        let expected = min(abs(UIFont.systemFont(ofSize: 16).descender) + 1, attachment.renderedSize.height)
        XCTAssertEqual(rect, CGRect(x: 0, y: -expected, width: attachment.renderedSize.width,
                                    height: attachment.renderedSize.height))
        XCTAssertEqual(attachment.renderedSize, CGSize(width: 36, height: 28))
        XCTAssertEqual(expected, 4.86, accuracy: 0.05)
    }

    // MARK: M7–M12 Rendering later

    func testM7_AskingForARenderQueuesOneAndReportsOnMain() {
        let attachment = inline("y_1")
        let log = watch(attachment)
        MathAttachment.beginCount = 0
        attachment.beginRenderingIfNeeded()
        XCTAssertNil(attachment.renderedImage, "never rendered inside the call")
        attachment.beginRenderingIfNeeded()
        attachment.beginRenderingIfNeeded()
        XCTAssertEqual(MathAttachment.beginCount, 3)
        XCTAssertTrue(MediaFixtures.spin(until: 5) { log.count > 0 })
        MediaFixtures.spin(0.2)
        XCTAssertEqual(log.count, 1)
        XCTAssertTrue(log.allOnMain)
        XCTAssertNotNil(attachment.renderedImage)
        XCTAssertFalse(attachment.renderFailed)
        attachment.beginRenderingIfNeeded()
        MediaFixtures.spin(0.2)
        XCTAssertEqual(log.count, 1)
    }

    func testM8_AnAttachmentReleasedBeforeItsTurnIsSkipped() {
        weak var gone: MathAttachment?
        autoreleasepool {
            let attachment = inline("z_2")
            gone = attachment
            attachment.beginRenderingIfNeeded()
        }
        XCTAssertNil(gone, "waiting for a render does not keep the attachment alive")
        MediaFixtures.spin(0.2)
    }

    func testM9_RenderingDirectlyAlwaysCallsOnLoadAtTheEnd() {
        let attachment = inline()
        let log = watch(attachment)
        attachment.performRender()
        XCTAssertEqual(log.count, 1, "called before the call returns")
        XCTAssertNotNil(attachment.renderedImage)
        let picture = attachment.renderedImage
        attachment.performRender()
        XCTAssertEqual(log.count, 2, "also when the formula was rendered already")
        XCTAssertTrue(attachment.renderedImage === picture, "the renderer hands out the same picture again")
    }

    func testM10_FormulaNoRendererAcceptsIsMarkedFailedAndStillReports() {
        let attachment = MathAttachment(latex: "x^2", isBlock: false, theme: unusable)
        let log = watch(attachment)
        MathAttachment.syncRenderHits = 0
        XCTAssertEqual(bounds(attachment), CGRect(x: 0, y: 0, width: 40, height: 20),
                       "the try at size time fails quietly and the placeholder is reserved")
        XCTAssertFalse(attachment.renderFailed, "only a queued or direct render marks the failure")
        XCTAssertEqual(MathAttachment.syncRenderHits, 0)
        attachment.beginRenderingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 5) { log.count > 0 })
        XCTAssertTrue(attachment.renderFailed)
        XCTAssertNil(attachment.renderedImage)
        XCTAssertEqual(log.count, 1)
        attachment.beginRenderingIfNeeded()
        MediaFixtures.spin(0.2)
        XCTAssertEqual(log.count, 1, "a failed formula is not queued again")
    }

    func testM11_FailedInlineFormulaReservesItsSourceTextInSmallMonospace() {
        let small = SelectableMarkdownTheme(baseFontSize: 0.5)
        let attachment = MathAttachment(latex: "\\alpha + \\beta", isBlock: false, theme: small)
        attachment.performRender()
        XCTAssertTrue(attachment.renderFailed)
        let font = UIFont.monospacedSystemFont(ofSize: 0.425, weight: .regular)
        let text = ("\\alpha + \\beta" as NSString).size(withAttributes: [.font: font])
        let height = max(ceil(text.height), 20)
        XCTAssertEqual(height, 20, "never lower than the inline placeholder")
        let rect = bounds(attachment, 330)
        XCTAssertEqual(rect.width, ceil(text.width) + 4)
        XCTAssertEqual(rect.height, 20)
        XCTAssertEqual(rect.origin.x, 0)
        XCTAssertEqual(rect.origin.y, -(abs(font.descender) + (20 - ceil(text.height))), accuracy: 0.001)
        XCTAssertEqual(bounds(attachment, 3).width, 3, "no wider than the line")
    }

    func testM12_FailedDisplayFormulaReservesTheLineAndAtLeastFortyFourPoints() {
        let small = SelectableMarkdownTheme(baseFontSize: 0.5)
        let attachment = MathAttachment(latex: "\\alpha + \\beta", isBlock: true, theme: small)
        attachment.performRender()
        XCTAssertTrue(attachment.renderFailed)
        XCTAssertEqual(bounds(attachment, 330), CGRect(x: 0, y: 0, width: 330, height: 44))

        let huge = MathAttachment(latex: "a + b + c + d", isBlock: true, theme: unusable)
        huge.performRender()
        XCTAssertTrue(huge.renderFailed)
        let font = UIFont.monospacedSystemFont(ofSize: 510, weight: .regular)
        let wrapped = ("a + b + c + d" as NSString).boundingRect(
            with: CGSize(width: 330, height: CGFloat.greatestFiniteMagnitude), options: [.usesLineFragmentOrigin],
            attributes: [.font: font], context: nil)
        XCTAssertGreaterThan(wrapped.height, 1000, "the source wraps at the line width")
        XCTAssertEqual(bounds(huge, 330), CGRect(x: 0, y: 0, width: 330, height: ceil(wrapped.height)))
    }

    // MARK: M13–M16 Drawn by the text system, and dropping the picture

    func testM13_InlineDrawableHandsThePictureToTheTextSystem() {
        let attachment = inline()
        attachment.inlineDrawable = true
        XCTAssertEqual(attachment.image?.size, CGSize(width: 1, height: 1), "setting the flag alone changes nothing")
        _ = bounds(attachment)
        XCTAssertTrue(attachment.image === attachment.renderedImage)

        let queued = inline("q_3")
        queued.inlineDrawable = true
        queued.performRender()
        XCTAssertTrue(queued.image === queued.renderedImage)

        let late = inline()
        _ = bounds(late)
        late.inlineDrawable = true
        XCTAssertEqual(late.image?.size, CGSize(width: 1, height: 1), "a flag set after rendering does not hand it over")
    }

    func testM14_DroppingTheRenderForAnAppearanceChangeClearsItAndAsksForANewView() {
        let attachment = inline()
        let log = watch(attachment)
        _ = bounds(attachment)
        attachment.invalidateRenderForInterfaceStyleChange()
        XCTAssertNil(attachment.renderedImage)
        XCTAssertEqual(attachment.renderedSize, .zero)
        XCTAssertEqual(attachment.renderedBaselineFromBottom, 0)
        XCTAssertTrue(attachment.needsViewRebuild)
        XCTAssertEqual(log.count, 0)
        XCTAssertEqual(attachment.image?.size, CGSize(width: 1, height: 1))
        XCTAssertEqual(boundsOffMain(attachment), CGRect(x: 0, y: 0, width: 40, height: 20))

        // Both ways of rendering work again.
        attachment.beginRenderingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 5) { log.count > 0 })
        XCTAssertNotNil(attachment.renderedImage)
        XCTAssertTrue(attachment.needsViewRebuild, "only the host clears the flag")
        attachment.invalidateRenderForInterfaceStyleChange()
        MathAttachment.syncRenderHits = 0
        XCTAssertEqual(bounds(attachment).size, attachment.renderedSize)
        XCTAssertEqual(MathAttachment.syncRenderHits, 1)
    }

    func testM15_DroppingTheRenderOfAnInlineDrawableFormulaLeavesTheTextSystemWithNoPicture() {
        let attachment = inline()
        attachment.inlineDrawable = true
        _ = bounds(attachment)
        attachment.invalidateRenderForInterfaceStyleChange()
        XCTAssertNil(attachment.image)
    }

    func testM16_DroppingDoesNothingForAFormulaWithoutAPicture() {
        let fresh = inline()
        fresh.invalidateRenderForInterfaceStyleChange()
        XCTAssertFalse(fresh.needsViewRebuild)

        let failed = MathAttachment(latex: "x^2", isBlock: false, theme: unusable)
        let log = watch(failed)
        failed.beginRenderingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 5) { log.count > 0 })
        failed.invalidateRenderForInterfaceStyleChange()
        XCTAssertTrue(failed.renderFailed, "a failure is kept")
        XCTAssertFalse(failed.needsViewRebuild)
        failed.beginRenderingIfNeeded()
        MediaFixtures.spin(0.2)
        XCTAssertEqual(log.count, 1, "and is not tried again")
    }

    // MARK: M17–M21 Views

    func testM17_RenderedInlineViewIsThePictureAtItsOwnSizeWhateverWidthIsAsked() throws {
        let attachment = inline()
        _ = bounds(attachment)
        for width in [12, 330, 600] as [CGFloat] {
            let view = try XCTUnwrap(attachment.makeView(width: width) as? UIImageView)
            XCTAssertTrue(view.image === attachment.renderedImage)
            XCTAssertEqual(view.frame, CGRect(origin: .zero, size: attachment.renderedSize))
            XCTAssertEqual(view.contentMode, .scaleAspectFit)
            XCTAssertTrue(view.subviews.isEmpty)
            XCTAssertTrue(view.gestureRecognizers?.isEmpty ?? true)
        }
        XCTAssertFalse(attachment.makeView(width: 330) === attachment.makeView(width: 330))
    }

    func testM18_RenderedDisplayViewCentresThePictureInTheAskedWidth() throws {
        let attachment = block()
        _ = bounds(attachment)
        let size = attachment.renderedSize
        let view = attachment.makeView(width: 330)
        XCTAssertFalse(view is UIImageView)
        XCTAssertEqual(view.frame, CGRect(x: 0, y: 0, width: 330, height: size.height))
        XCTAssertEqual(view.subviews.count, 1)
        let picture = try XCTUnwrap(view.subviews[0] as? UIImageView)
        XCTAssertTrue(picture.image === attachment.renderedImage)
        XCTAssertEqual(picture.contentMode, .scaleAspectFit)
        XCTAssertEqual(picture.frame, CGRect(x: (330 - size.width) / 2, y: 0, width: size.width, height: size.height))

        let narrow = attachment.makeView(width: 10)
        XCTAssertEqual(narrow.frame, CGRect(x: 0, y: 0, width: 10, height: size.height))
        XCTAssertEqual(narrow.subviews[0].frame, CGRect(x: 0, y: 0, width: 10, height: size.height),
                       "wider than the view: squeezed to it, same height, picture scaled to fit")
    }

    func testM19_UnrenderedViewShowsTheSourceAndQueuesARender() throws {
        let attachment = inline("k_4")
        let log = watch(attachment)
        MathAttachment.beginCount = 0
        let label = try XCTUnwrap(attachment.makeView(width: 330) as? UILabel)
        XCTAssertEqual(MathAttachment.beginCount, 1)
        XCTAssertNil(attachment.renderedImage, "building a view never renders inside the call")
        XCTAssertEqual(label.text, "k_4")
        XCTAssertEqual(label.font, .monospacedSystemFont(ofSize: 13.6, weight: .regular))
        XCTAssertEqual(label.textColor, theme.secondaryLabelColor)
        XCTAssertEqual(label.numberOfLines, 0)
        XCTAssertEqual(label.semanticContentAttribute, .forceLeftToRight)
        XCTAssertNotEqual(label.textAlignment, .center)
        let fitted = UILabel()
        fitted.text = "k_4"
        fitted.font = label.font
        fitted.numberOfLines = 0
        fitted.sizeToFit()
        XCTAssertEqual(label.frame, CGRect(x: 0, y: 0, width: fitted.frame.width, height: max(fitted.frame.height, 20)))
        XCTAssertEqual(label.frame.height, 20)
        XCTAssertTrue(MediaFixtures.spin(until: 5) { log.count > 0 })
        XCTAssertNotNil(attachment.renderedImage)
        XCTAssertEqual(label.text, "k_4", "a built view never changes; the host asks for a new one")

        let narrow = try XCTUnwrap(inline("a + b + c + d + e").makeView(width: 30) as? UILabel)
        XCTAssertEqual(narrow.frame.width, 30, "no wider than asked")
    }

    func testM20_UnrenderedDisplayViewIsCentredFullWidthAndAtLeastFortyFourPoints() throws {
        let attachment = MathAttachment(latex: "a + b", isBlock: true, theme: unusable)
        attachment.performRender()
        let small = MathAttachment(latex: "a + b", isBlock: true, theme: SelectableMarkdownTheme(baseFontSize: 0.5))
        small.performRender()
        let low = try XCTUnwrap(small.makeView(width: 330) as? UILabel)
        XCTAssertEqual(low.frame, CGRect(x: 0, y: 0, width: 330, height: 44))
        XCTAssertEqual(low.textAlignment, .center)
        XCTAssertEqual(low.text, "a + b")
        XCTAssertEqual(low.numberOfLines, 0)
        XCTAssertEqual(low.semanticContentAttribute, .forceLeftToRight)

        let tall = try XCTUnwrap(attachment.makeView(width: 330) as? UILabel)
        let fitted = tall.sizeThatFits(CGSize(width: 330, height: CGFloat.greatestFiniteMagnitude))
        XCTAssertEqual(tall.frame, CGRect(x: 0, y: 0, width: 330, height: ceil(fitted.height)))
        XCTAssertGreaterThan(tall.frame.height, 500)
    }

    func testM21_BuildingAViewForAFailedOrRenderedFormulaQueuesNothing() {
        let failed = MathAttachment(latex: "x^2", isBlock: false, theme: unusable)
        failed.beginRenderingIfNeeded()
        MediaFixtures.spin(0.3)
        XCTAssertTrue(failed.renderFailed)
        let rendered = inline()
        _ = bounds(rendered)
        let failedLog = watch(failed)
        let renderedLog = watch(rendered)
        MathAttachment.beginCount = 0
        _ = failed.makeView(width: 330)
        _ = rendered.makeView(width: 330)
        MediaFixtures.spin(0.2)
        XCTAssertEqual(MathAttachment.beginCount, 0)
        XCTAssertEqual(failedLog.count, 0)
        XCTAssertEqual(renderedLog.count, 0)
    }
}
