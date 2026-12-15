import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Rules X of `docs/cleanroom/ios/chat-markdown-wrapper.md`: the three small holes left in files that were
/// otherwise kept (making the text view, two support helpers, the head of the theme).
@MainActor
final class ChatMarkdownWrapperHolesContractTests: XCTestCase {
    private var rigs: [WrapperRig] = []

    override func tearDown() {
        rigs.forEach { $0.close() }
        rigs = []
        super.tearDown()
    }

    private func rig(_ markdown: String, configure: (WrapperInputs) -> Void = { _ in }) -> WrapperRig {
        let rig = WrapperRig(markdown, configure: configure)
        rigs.append(rig)
        return rig
    }

    // MARK: X1 making the text view

    func testX1_ANewTextViewHasItsDelegateCallbacksLinkActionAndVerticalPriorities() throws {
        var log: [String] = []
        let rig = rig("Hello") {
            $0.onTapBlank = { _ in log.append("tap") }
            $0.onCopyScreenshot = { log.append("shot") }
            $0.onReadAloud = { log.append("read") }
            $0.onSpeakText = { log.append("speak " + $0) }
        }
        let view = rig.textView
        XCTAssertTrue(view.delegate is SelectableMarkdownView.Coordinator)
        view.onTapBlank?(.zero); view.onCopyScreenshot?(); view.onReadAloud?(); view.onSpeakText?("x")
        XCTAssertEqual(log, ["tap", "shot", "read", "speak x"])
        try XCTUnwrap(rig.coordinator.openURL)(XCTUnwrap(URL(string: "https://example.com/a")))
        XCTAssertEqual(rig.inputs.opened, ["first https://example.com/a"])
        XCTAssertEqual(view.contentHuggingPriority(for: .vertical), .required)
        XCTAssertEqual(view.contentCompressionResistancePriority(for: .vertical), .required)
        XCTAssertEqual(view.contentHuggingPriority(for: .horizontal), .defaultLow, "horizontal priorities are UIKit's")
        XCTAssertEqual(view.contentCompressionResistancePriority(for: .horizontal), .defaultHigh)
    }

    func testX1_ANewTextViewAlwaysGetsItsTextAndAMessagesRendererIsKeptAcrossViews() throws {
        let message = UUID()
        let markdown = "Intro\n\n```swift\nlet a = 1\n```\n\nTail"
        let rig = rig(markdown) { $0.messageId = message }
        rig.settle(0.3)
        let view = rig.textView
        let renderer = rig.coordinator.renderer
        let coordinator = rig.coordinator
        let code = try XCTUnwrap(rig.attachments(CodeBlockAttachment.self).first)
        XCTAssertTrue(SelectableMarkdownView.messageRenderers.renderer(for: message, else: MarkdownNSRenderer()) === renderer)

        rig.set { $0.mounted = false }
        XCTAssertNil(rig.textViewIfAny)
        rig.set { $0.mounted = true }
        rig.settle(0.3)

        XCTAssertFalse(rig.textView === view)
        XCTAssertFalse(rig.coordinator === coordinator)
        XCTAssertTrue(rig.coordinator.renderer === renderer, "the same message, the same renderer")
        XCTAssertEqual(rig.shownText, view.textStorage.string, "the new view was rendered in full")
        XCTAssertEqual(rig.textView.rawMarkdown, markdown)
        XCTAssertTrue(rig.attachments(CodeBlockAttachment.self).first === code, "so the code block is the same object")
        XCTAssertEqual(rig.textView.attachmentViews.count, 1)
    }

    // MARK: X2 support helpers

    func testX2_PercentEncodingAPathSegmentTwiceChangesNothing() {
        XCTAssertEqual(percentEncodePathSegmentIdempotent("a b"), "a%20b")
        XCTAssertEqual(percentEncodePathSegmentIdempotent("a%20b"), "a%20b")
        XCTAssertEqual(percentEncodePathSegmentIdempotent("plain-name_1.png"), "plain-name_1.png")
        XCTAssertEqual(percentEncodePathSegmentIdempotent("图 片.png"), "%E5%9B%BE%20%E7%89%87.png")
        XCTAssertEqual(percentEncodePathSegmentIdempotent("a?b#c"), "a%3Fb%23c")
        XCTAssertEqual(percentEncodePathSegmentIdempotent("a/b"), "a/b", "a slash is allowed in a path")
        XCTAssertEqual(percentEncodePathSegmentIdempotent("50%"), "50%25", "a stray percent sign cannot be decoded, so the text is taken as it is")
        XCTAssertEqual(percentEncodePathSegmentIdempotent(""), "")
        XCTAssertEqual(encodeRawSenkoURL("senko://workspace/sub dir/pic 1.png")?.absoluteString,
                       "senko://workspace/sub%20dir/pic%201.png")
    }

    func testX2_TheThreeAttributeKeysKeepTheirRawNames() {
        XCTAssertEqual(NSAttributedString.Key.inlineCodeBackground.rawValue, "senkoInlineCodeBackground")
        XCTAssertEqual(NSAttributedString.Key.inlineCodeText.rawValue, "senkoInlineCodeText")
        XCTAssertEqual(NSAttributedString.Key.blockquoteDepth.rawValue, "senkoBlockquoteDepth")
        // The renderer writes the quote depth under the raw name; the text view reads it through the key.
        let rendered = renderMarkdownBlocks(MarkdownContent("> quoted `code`").blocks)
        XCTAssertEqual(rendered.attribute(.blockquoteDepth, at: 0, effectiveRange: nil) as? Int, 1)
        let code = (rendered.string as NSString).range(of: "code").location
        XCTAssertEqual(rendered.attribute(.inlineCodeText, at: code, effectiveRange: nil) as? String, "code")
        XCTAssertNotNil(rendered.attribute(.inlineCodeBackground, at: code, effectiveRange: nil))
    }

    // MARK: X3 the head of the theme

    func testX3_TheThemeDefaultsTo16Point5AndFixedCorners() {
        let standard = SelectableMarkdownTheme()
        XCTAssertEqual(standard.baseFontSize, 16.5)
        XCTAssertEqual(standard.codeBlockCornerRadius, 8)
        XCTAssertEqual(standard.inlineCodeCornerRadius, 5)
        XCTAssertEqual(standard.baseFont, UIFont.systemFont(ofSize: 16.5))
        XCTAssertEqual(SelectableMarkdownTheme(baseFontSize: nil).baseFontSize, 16.5)

        let large = SelectableMarkdownTheme(baseFontSize: 40)
        XCTAssertEqual(large.baseFontSize, 40)
        XCTAssertEqual(large.baseFont, UIFont.systemFont(ofSize: 40))
        XCTAssertEqual(large.codeBlockCornerRadius, 8)
        XCTAssertEqual(large.inlineCodeCornerRadius, 5)
        XCTAssertEqual(large.headingFont(level: 1).pointSize, 60)
        XCTAssertEqual(large.codeBlockFont.pointSize, 34)
    }
}
