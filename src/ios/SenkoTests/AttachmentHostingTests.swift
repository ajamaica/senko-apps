import XCTest
import UIKit
@testable import Senko

/// Pins that the chat text view (the one chat messages use) hosts a view for every
/// attachment kind. Guards the PR #79 class of bug: an attachment that reserves
/// space but never gets a view.
@MainActor
final class AttachmentHostingTests: XCTestCase {
    private let markdown = """
    Intro paragraph.

    ```swift
    let x = 1
    ```

    | A | B |
    |---|---|
    | 1 | 2 |

    ---

    $$E = mc^2$$

    ![photo](senko://attachments/missing-photo.png)

    ![clip](senko://attachments/missing-clip.mp4)

    ![sound](senko://attachments/missing-sound.mp3)

    ```choices
    {"prompt":"Pick","options":[{"label":"Yes"},{"label":"No"}]}
    ```

    ```document
    {"v":1,"path":"/var/senko/shared/Documents/Q3 Report.docx","title":"Q3 Report","preview":"Revenue grew","words":2}
    ```

    ```code-project
    {"id":"6F1C2A34-8B7D-4E59-9A0B-1C2D3E4F5A6B","name":"senko","task":"fix the blank chat"}
    ```
    """

    private func hostedTextView() -> SelectableMarkdownTextView {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 2000))
        let tv = SelectableMarkdownTextView()
        tv.frame = CGRect(x: 0, y: 0, width: 360, height: 2000)
        window.addSubview(tv)
        window.isHidden = false
        tv.attributedText = renderMarkdownBlocks(MarkdownContent(markdown).blocks)
        tv.layoutIfNeeded()
        tv.updateAttachmentViews()
        return tv
    }

    private func attachments(in tv: SelectableMarkdownTextView) -> [NSTextAttachment] {
        var found: [NSTextAttachment] = []
        let storage = tv.attributedText ?? NSAttributedString()
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if let a = value as? NSTextAttachment { found.append(a) }
        }
        return found
    }

    func testFixtureContainsEveryAttachmentKind() {
        let kinds = Set(attachments(in: hostedTextView()).map { String(describing: type(of: $0)) })
        for expected in ["CodeBlockAttachment", "TableAttachment", "ThematicBreakAttachment",
                         "MathAttachment", "ImageAttachment", "VideoAttachment",
                         "AudioAttachment", "ChoicesAttachment", "DocumentAttachment",
                         "CodeProjectAttachment"] {
            XCTAssertTrue(kinds.contains(expected), "fixture is missing \(expected); found \(kinds.sorted())")
        }
    }

    func testLayoutClearsAStaleContentOffset() {
        // A leftover offset slid a reply's text up over its row's header.
        let tv = hostedTextView()
        tv.contentOffset = CGPoint(x: 0, y: 40)
        tv.setNeedsLayout()
        tv.layoutIfNeeded()
        XCTAssertEqual(tv.contentOffset, .zero)
    }

    func testEveryAttachmentGetsAHostedView() {
        let tv = hostedTextView()
        for attachment in attachments(in: tv) {
            let view = tv.attachmentViewMap[ObjectIdentifier(attachment)]
            XCTAssertNotNil(view, "no hosted view for \(type(of: attachment))")
            XCTAssertNotNil(view?.superview, "hosted view for \(type(of: attachment)) is not in the hierarchy")
        }
    }

    /// Streaming re-renders produce a NEW CodeBlockAttachment at the same block index;
    /// the text view must reuse the previous view (cache branch before the protocol
    /// dispatch), or code blocks flicker while a reply streams.
    func testCodeBlockViewIsReusedWhenContentChanges() {
        let tv = hostedTextView()
        guard let code = attachments(in: tv).first(where: { $0 is CodeBlockAttachment }) else {
            return XCTFail("no code block in fixture")
        }
        let first = tv.attachmentViewMap[ObjectIdentifier(code)]
        XCTAssertNotNil(first)

        let edited = markdown.replacingOccurrences(of: "let x = 1", with: "let x = 1\nlet y = 2")
        tv.attributedText = renderMarkdownBlocks(MarkdownContent(edited).blocks)
        tv.layoutIfNeeded()
        tv.updateAttachmentViews()

        guard let newCode = attachments(in: tv).first(where: { $0 is CodeBlockAttachment }) else {
            return XCTFail("no code block after edit")
        }
        XCTAssertFalse(newCode === code, "re-render should produce a new attachment object")
        XCTAssertTrue(first === tv.attachmentViewMap[ObjectIdentifier(newCode)], "code block view was rebuilt")
    }

    func testEveryAttachmentKindProvidesAView() {
        let tv = hostedTextView()
        for attachment in attachments(in: tv) {
            XCTAssertTrue(attachment is AttachmentViewProviding,
                          "\(type(of: attachment)) does not conform to AttachmentViewProviding")
        }
    }
}
