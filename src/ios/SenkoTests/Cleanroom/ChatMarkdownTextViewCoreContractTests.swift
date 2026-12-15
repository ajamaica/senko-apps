import UIKit
import XCTest
@testable import Senko

/// Rules K of `docs/cleanroom/ios/chat-markdown-textview.md`: construction, flags, colour change, render signal.
@MainActor
final class ChatMarkdownTextViewCoreContractTests: XCTestCase {
    private var windows: [UIWindow] = []
    private var folder: URL!

    override func setUp() async throws {
        folder = try MediaFixtures.folder()
    }

    override func tearDown() async throws {
        for window in windows { window.isHidden = true }
        windows = []
        try? FileManager.default.removeItem(at: folder)
    }

    private func window() -> UIWindow {
        let window = TextViewFixtures.window()
        windows.append(window)
        return window
    }

    // MARK: K1–K5 construction

    func testK1_TextSystemIsTextKitOneWithTheSenkoLayoutManager() {
        let view = SelectableMarkdownTextView()
        XCTAssertEqual(view.frame, .zero)
        XCTAssertTrue(view.layoutManager is SenkoLayoutManager)
        XCTAssertTrue((view.textStorage as Any) is NSTextStorage)
        XCTAssertEqual(view.layoutManager.textContainers.count, 1)
        XCTAssertTrue(view.layoutManager.textContainers.first === view.textContainer)
        XCTAssertTrue(view.textStorage.layoutManagers.first === view.layoutManager)
    }

    func testK2_ContainerAndInsets() {
        let view = SelectableMarkdownTextView()
        XCTAssertEqual(view.textContainer.lineFragmentPadding, 0)
        XCTAssertTrue(view.textContainer.widthTracksTextView)
        XCTAssertEqual(view.textContainer.lineBreakMode, .byWordWrapping)
        XCTAssertEqual(view.textContainerInset, UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0))
        XCTAssertEqual(view.contentInset, .zero)
    }

    func testK3_ViewProperties() {
        let view = SelectableMarkdownTextView()
        XCTAssertFalse(view.isEditable)
        XCTAssertTrue(view.isSelectable)
        XCTAssertFalse(view.isScrollEnabled)
        XCTAssertEqual(view.backgroundColor, .clear)
        XCTAssertTrue(view.clipsToBounds)
        XCTAssertEqual(view.textDragInteraction?.isEnabled, false)
        XCTAssertEqual(view.linkTextAttributes.count, 2)
        XCTAssertEqual(view.linkTextAttributes[.foregroundColor] as? UIColor, SelectableMarkdownTheme().linkColor)
        XCTAssertEqual(view.linkTextAttributes[.underlineStyle] as? Int, NSUnderlineStyle.single.rawValue)
        // Left at UIKit's defaults.
        let plain = UITextView()
        XCTAssertEqual(view.contentMode, plain.contentMode)
        XCTAssertEqual(view.dataDetectorTypes, plain.dataDetectorTypes)
        XCTAssertEqual(view.isAccessibilityElement, plain.isAccessibilityElement)
        XCTAssertNil(view.accessibilityLabel)
        XCTAssertNil(view.accessibilityIdentifier)
        XCTAssertEqual(view.contentHuggingPriority(for: .vertical), plain.contentHuggingPriority(for: .vertical))
    }

    func testK4_StartingState() {
        let view = SelectableMarkdownTextView()
        XCTAssertTrue(view.attachmentViews.isEmpty)
        XCTAssertTrue(view.attachmentViewMap.isEmpty)
        XCTAssertEqual(view.rawMarkdown, "")
        XCTAssertEqual(view.lastComputedHeight, 0)
        XCTAssertFalse(view.hasScheduledRecoveryForCurrentContent)
        XCTAssertNil(view.onTapBlank)
        XCTAssertNil(view.onCopyScreenshot)
        XCTAssertNil(view.onReadAloud)
        XCTAssertNil(view.onSpeakText)
        XCTAssertFalse(view.needsAttachmentRecovery)
        XCTAssertEqual(view.asyncAttachmentRenderSignal(), 0)
    }

    func testK5_TwoRecognisersOfItsOwnInOrder() throws {
        let view = SelectableMarkdownTextView()
        let (tap, press) = try TextViewFixtures.ownRecognisers(view)
        XCTAssertTrue(type(of: tap) == UITapGestureRecognizer.self)
        XCTAssertTrue(type(of: press) == UILongPressGestureRecognizer.self)
        XCTAssertTrue(tap.delegate === view)
        XCTAssertTrue(press.delegate === view)
        XCTAssertEqual(tap.numberOfTapsRequired, 1)
        XCTAssertEqual(tap.numberOfTouchesRequired, 1)
        XCTAssertTrue(tap.cancelsTouchesInView)
        XCTAssertFalse(tap.delaysTouchesBegan)
        XCTAssertTrue(tap.delaysTouchesEnded)
        XCTAssertEqual(press.minimumPressDuration, 0)
        XCTAssertFalse(press.cancelsTouchesInView)
        XCTAssertFalse(press.delaysTouchesBegan)
        XCTAssertFalse(press.delaysTouchesEnded)
        XCTAssertEqual(press.numberOfTouchesRequired, 1)
    }

    // MARK: K6–K7 recovery

    func testK6_ResetClearsOnlyTheRecoveryFlag() {
        let view = TextViewFixtures.hosted("```\ncode\n```", in: window())
        view.hasScheduledRecoveryForCurrentContent = true
        view.rawMarkdown = "kept"
        view.lastComputedHeight = 12
        view.resetAttachmentRecoveryState()
        XCTAssertFalse(view.hasScheduledRecoveryForCurrentContent)
        XCTAssertEqual(view.rawMarkdown, "kept")
        XCTAssertEqual(view.lastComputedHeight, 12)
        XCTAssertEqual(view.attachmentViews.count, 1)
    }

    func testK7_RecoveryIsNeededWhenAViewIsMissingOrDetached() {
        let host = window()
        XCTAssertFalse(TextViewFixtures.hosted("plain text", in: host).needsAttachmentRecovery)

        let view = TextViewFixtures.hosted("before\n\n```\ncode\n```\n\n---\n\nafter", in: host, pass: false)
        XCTAssertTrue(view.needsAttachmentRecovery, "two attachments, no views")
        view.layoutIfNeeded()
        view.updateAttachmentViews()
        XCTAssertEqual(view.attachmentViews.count, 2)
        XCTAssertFalse(view.needsAttachmentRecovery)

        view.attachmentViews[1].removeFromSuperview()
        XCTAssertTrue(view.needsAttachmentRecovery, "a view left the text view")
        host.addSubview(view.attachmentViews[1])
        XCTAssertTrue(view.needsAttachmentRecovery, "a view under another parent")
        view.addSubview(view.attachmentViews[1])
        XCTAssertFalse(view.needsAttachmentRecovery)

        view.clearAllAttachmentViews()
        XCTAssertTrue(view.needsAttachmentRecovery)
    }

    func testK7_AnAttachmentWithoutAViewKeepsRecoveryNeeded() {
        let view = SelectableMarkdownTextView()
        view.frame = CGRect(x: 0, y: 0, width: 360, height: 400)
        window().addSubview(view)
        let text = NSMutableAttributedString(string: "a ")
        text.append(NSAttributedString(attachment: NSTextAttachment()))
        view.attributedText = text
        view.layoutIfNeeded()
        view.updateAttachmentViews()
        XCTAssertTrue(view.attachmentViews.isEmpty)
        XCTAssertTrue(view.attachmentViewMap.isEmpty)
        XCTAssertTrue(view.needsAttachmentRecovery)
    }

    // MARK: K8 light and dark

    func testK8_AColourChangeDropsEveryRenderedFormula() throws {
        let view = TextViewFixtures.hosted("Inline $x^2$ and\n\n$$y = 1$$\n\nend", in: window())
        let formulas = TextViewFixtures.attachments(in: view).compactMap { $0 as? MathAttachment }
        XCTAssertEqual(formulas.count, 2)
        for formula in formulas { formula.performRender() }
        TextViewFixtures.spin(0.2)
        XCTAssertTrue(formulas.allSatisfy { $0.renderedImage != nil })
        for formula in formulas { formula.needsViewRebuild = false }

        // The same appearance as now: nothing.
        view.traitCollectionDidChange(view.traitCollection)
        XCTAssertTrue(formulas.allSatisfy { $0.renderedImage != nil })
        XCTAssertTrue(formulas.allSatisfy { !$0.needsViewRebuild })

        // A change that is not about colour: nothing.
        let larger = view.traitCollection.modifyingTraits { $0.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge }
        view.traitCollectionDidChange(larger)
        XCTAssertTrue(formulas.allSatisfy { $0.renderedImage != nil })

        // The other appearance.
        let now = view.traitCollection.userInterfaceStyle
        let other = view.traitCollection.modifyingTraits { $0.userInterfaceStyle = now == .dark ? .light : .dark }
        view.traitCollectionDidChange(other)
        XCTAssertTrue(formulas.allSatisfy { $0.renderedImage == nil }, "dropped at once")
        XCTAssertTrue(formulas.allSatisfy { $0.needsViewRebuild })
        // The coalesced refresh renders them again and consumes the flags.
        XCTAssertTrue(TextViewFixtures.spin(until: 3) { formulas.allSatisfy { $0.renderedImage != nil } })
        XCTAssertTrue(TextViewFixtures.spin(until: 3) { formulas.allSatisfy { !$0.needsViewRebuild } })
    }

    // MARK: K9 render signal

    func testK9_SignalIsZeroWithoutLoadedMedia() {
        let host = window()
        XCTAssertEqual(SelectableMarkdownTextView().asyncAttachmentRenderSignal(), 0)
        XCTAssertEqual(TextViewFixtures.hosted("text\n\n```\ncode\n```\n\n| A |\n|---|\n| 1 |", in: host)
            .asyncAttachmentRenderSignal(), 0)
        let missing = TextViewFixtures.hosted("![](file:///no/such/picture.png)", in: host)
        XCTAssertEqual(missing.asyncAttachmentRenderSignal(), 0)
    }

    func testK9_SignalSumsLoadedPicturesAndRenderedFormulas() throws {
        let one = try MediaFixtures.png(120, 60, at: folder.appendingPathComponent("one.png"))
        let two = try MediaFixtures.png(120, 30, at: folder.appendingPathComponent("two.png"))
        let view = TextViewFixtures.hosted("![](\(one.absoluteString))\n\n![](\(two.absoluteString))\n\n$$y = 1$$", in: window())
        let pictures = TextViewFixtures.attachments(in: view).compactMap { $0 as? ImageAttachment }
        XCTAssertEqual(pictures.count, 2)
        XCTAssertTrue(TextViewFixtures.spin(until: 5) { pictures.allSatisfy { $0.loadedImage != nil } })
        let formula = try TextViewFixtures.first(MathAttachment.self, in: view)
        formula.onLoad = nil
        formula.performRender()
        let heights = pictures.map { $0.loadedImage?.size.height ?? 0 } + [formula.renderedSize.height]
        XCTAssertEqual(pictures.map { $0.loadedImage?.size.height }, [60, 30])
        XCTAssertGreaterThan(formula.renderedSize.height, 0)
        XCTAssertEqual(view.asyncAttachmentRenderSignal(), Int(heights.reduce(0, +).rounded()))
    }
}
