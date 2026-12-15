import ObjectiveC
import UIKit
import XCTest
@testable import Senko

/// Rules S of `docs/cleanroom/ios/chat-markdown-textview.md`: selection, gestures, the edit menu and copying.
@MainActor
final class ChatMarkdownTextViewSelectionContractTests: XCTestCase {
    private var windows: [UIWindow] = []
    private var rigs: [TextViewListRig] = []

    private let paragraph = "Swift is a general-purpose programming language built using a modern approach to safety, performance and software design patterns."

    override func tearDown() async throws {
        UIPasteboard.general.items = []
        for window in windows { window.isHidden = true }
        for rig in rigs { rig.close() }
        windows = []
        rigs = []
    }

    private func window() -> UIWindow {
        let window = TextViewFixtures.window()
        windows.append(window)
        return window
    }

    private func rig(_ markdown: String) -> TextViewListRig {
        let rig = TextViewListRig(markdown, layout: UICollectionViewFlowLayout())
        rigs.append(rig)
        return rig
    }

    private func ownRecognisers(_ view: SelectableMarkdownTextView) throws -> (tap: UITapGestureRecognizer, press: UILongPressGestureRecognizer) {
        try TextViewFixtures.ownRecognisers(view)
    }

    private func tap(at point: CGPoint, in view: SelectableMarkdownTextView, state: UIGestureRecognizer.State = .ended) {
        let stand = StandInTap()
        stand.point = point
        stand.reference = view
        stand.fixedState = state
        view.handleInlineCodeTap(stand)
    }

    private func press(at point: CGPoint, in view: SelectableMarkdownTextView, state: UIGestureRecognizer.State) {
        let stand = StandInPress()
        stand.point = point
        stand.reference = view
        stand.fixedState = state
        view.handleSelectionDragTrack(stand)
    }

    /// The middle of the glyphs of `text`, as the old code looks points up (container coordinates).
    private func middle(of text: String, in view: UITextView) -> CGPoint {
        let rect = TextViewFixtures.glyphs(of: text, in: view)
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    private func menu(of view: SelectableMarkdownTextView) -> RecordingMenuBuilder {
        let builder = RecordingMenuBuilder()
        view.buildMenu(with: builder)
        return builder
    }

    private func command(_ title: String, in view: SelectableMarkdownTextView) throws -> Selector {
        try XCTUnwrap(menu(of: view).commands.first { $0.title == title }, "no \(title) in the menu").action
    }

    // MARK: S1 selection state

    func testS1_TheListIsToldWhenASelectionAppearsAndGoes() {
        let rig = rig(paragraph)
        XCTAssertFalse(rig.list.hasActiveTextSelection)
        rig.text.selectedRange = NSRange(location: 0, length: 5)
        rig.text.updateSelectionState()
        XCTAssertTrue(rig.list.hasActiveTextSelection)
        // Only a change is reported: a value the list changed meanwhile is left alone.
        rig.list.hasActiveTextSelection = false
        rig.text.selectedRange = NSRange(location: 0, length: 9)
        rig.text.updateSelectionState()
        XCTAssertFalse(rig.list.hasActiveTextSelection)
        rig.list.hasActiveTextSelection = true
        rig.text.selectedRange = NSRange(location: 3, length: 0)
        rig.text.updateSelectionState()
        XCTAssertFalse(rig.list.hasActiveTextSelection)
    }

    func testS1_WithoutAListTheStateIsStillKept() {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        view.selectedRange = NSRange(location: 0, length: 5)
        view.updateSelectionState()
        // Moved under a list afterwards: no change, so nothing is reported.
        let host = window()
        let list = NoAnimationCollectionView(frame: host.bounds, collectionViewLayout: UICollectionViewFlowLayout())
        host.addSubview(list)
        list.addSubview(view)
        view.updateSelectionState()
        XCTAssertFalse(list.hasActiveTextSelection)
    }

    // MARK: S2–S3 following the finger

    func testS2_TheTrackerWiresTheListOnlyWhileThereIsASelection() {
        let rig = rig(paragraph)
        press(at: CGPoint(x: 10, y: 10), in: rig.text, state: .began)
        XCTAssertNil(rig.list.onAutoScrollStep, "no selection")
        rig.text.selectedRange = NSRange(location: 0, length: 5)
        rig.text.updateSelectionState()
        press(at: CGPoint(x: 10, y: 10), in: rig.text, state: .began)
        XCTAssertNotNil(rig.list.onAutoScrollStep)
        rig.list.onAutoScrollStep = nil
        press(at: CGPoint(x: 10, y: 10), in: rig.text, state: .changed)
        XCTAssertNotNil(rig.list.onAutoScrollStep, "set again on every move")
        press(at: CGPoint(x: 10, y: 10), in: rig.text, state: .possible)
        XCTAssertNotNil(rig.list.onAutoScrollStep)
        for state in [UIGestureRecognizer.State.ended, .cancelled, .failed] {
            rig.list.onAutoScrollStep = { _ in }
            press(at: CGPoint(x: 10, y: 10), in: rig.text, state: state)
            XCTAssertNil(rig.list.onAutoScrollStep)
        }
    }

    func testS3_AStepExtendsTheMovingEndToThePoint() throws {
        let rig = rig(paragraph + "\n\n" + paragraph)
        let view = rig.text
        view.selectedRange = NSRange(location: 9, length: 9)
        view.updateSelectionState()
        press(at: .zero, in: view, state: .began)
        let step = try XCTUnwrap(rig.list.onAutoScrollStep)
        // The end moves at first.
        func point(_ word: String) -> CGPoint {
            let rect = TextViewFixtures.glyphs(of: word, in: view)
            return view.convert(CGPoint(x: rect.minX + 1, y: rect.midY + 4), to: rig.list)
        }
        XCTAssertEqual(TextViewFixtures.index(of: "modern", in: view), 62)
        step(point("modern"))
        XCTAssertEqual(view.selectedRange, NSRange(location: 9, length: 53))
        step(point("modern"))
        XCTAssertEqual(view.selectedRange, NSRange(location: 9, length: 53), "the same range is not set again")

        // A point before the start: the handles cross, and the range runs from the point to the old start.
        step(point("Swift"))
        XCTAssertEqual(view.selectedRange, NSRange(location: 0, length: 9))

        // The start changed while the end stayed: now the start follows.
        view.selectedRange = NSRange(location: 0, length: 20)
        view.updateSelectionState()
        view.selectedRange = NSRange(location: 4, length: 16)
        view.updateSelectionState()
        XCTAssertEqual(TextViewFixtures.index(of: "is a", in: view), 6)
        step(point("is a"))
        XCTAssertEqual(view.selectedRange, NSRange(location: 6, length: 14))

        // The closure itself does not ask for a selection: a caret is extended as well.
        view.selectedRange = NSRange(location: 3, length: 0)
        step(point("modern"))
        XCTAssertEqual(view.selectedRange, NSRange(location: 3, length: 59))
    }

    // MARK: S4–S5 first responder

    func testS4S5_FocusIsReportedToTheListAndClearedOnResign() {
        let rig = rig(paragraph)
        rig.window.makeKeyAndVisible()
        XCTAssertTrue(rig.text.becomeFirstResponder())
        XCTAssertTrue(rig.list.trackedTextResponder === rig.text)
        XCTAssertFalse(rig.list.offsetLocked)
        rig.text.selectedRange = NSRange(location: 0, length: 5)
        rig.text.updateSelectionState()
        rig.list.onAutoScrollStep = { _ in }
        XCTAssertTrue(rig.list.hasActiveTextSelection)

        XCTAssertTrue(rig.text.resignFirstResponder())
        XCTAssertNil(rig.list.trackedTextResponder)
        XCTAssertFalse(rig.list.offsetLocked)
        XCTAssertFalse(rig.list.hasActiveTextSelection)

        // Another view's entry is left alone.
        let other = UIView()
        rig.list.trackedTextResponder = other
        _ = rig.text.resignFirstResponder()
        XCTAssertTrue(rig.list.trackedTextResponder === other)
        XCTAssertFalse(rig.list.hasActiveTextSelection)
    }

    func testS5_ResigningWhileASnapshotIsAppliedStillResigns() {
        let rig = rig(paragraph)
        rig.window.makeKeyAndVisible()
        XCTAssertTrue(rig.text.becomeFirstResponder())
        rig.list.isApplyingSnapshot = true
        XCTAssertTrue(rig.text.resignFirstResponder())
        XCTAssertFalse(rig.text.isFirstResponder)
        XCTAssertNil(rig.list.trackedTextResponder)
        rig.list.isApplyingSnapshot = false
    }

    // MARK: S8, S10 recognisers

    /// A recogniser without touches reports the middle of the view's bounds; the bounds are moved so that middle is `point`.
    private func aim(_ view: SelectableMarkdownTextView, at point: CGPoint, _ recogniser: UIGestureRecognizer,
                     file: StaticString = #filePath, line: UInt = #line) {
        view.contentOffset = CGPoint(x: point.x - view.bounds.width / 2, y: point.y - view.bounds.height / 2)
        let seen = recogniser.location(in: view)
        XCTAssertEqual(seen.x, point.x, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(seen.y, point.y, accuracy: 0.5, file: file, line: line)
    }

    func testS8_WhereTheTapRecogniserMayBegin() throws {
        let view = TextViewFixtures.hosted("Plain words with `inline code` and a [link](https://example.com) here.\n\n---", in: window())
        let tap = try ownRecognisers(view).tap

        aim(view, at: middle(of: "inline code", in: view), tap)
        XCTAssertTrue(view.gestureRecognizerShouldBegin(tap), "inline code")
        view.selectedRange = NSRange(location: 0, length: 3)
        XCTAssertFalse(view.gestureRecognizerShouldBegin(tap), "never with a selection")
        view.selectedRange = NSRange(location: 0, length: 0)

        aim(view, at: middle(of: "link", in: view), tap)
        XCTAssertFalse(view.gestureRecognizerShouldBegin(tap), "a link is UIKit's")
        aim(view, at: middle(of: "Plain", in: view), tap)
        XCTAssertFalse(view.gestureRecognizerShouldBegin(tap), "plain text is left to selection")

        let blank = CGPoint(x: 300, y: 1000)
        aim(view, at: blank, tap)
        XCTAssertFalse(view.gestureRecognizerShouldBegin(tap), "empty space without a handler")
        view.onTapBlank = { _ in }
        XCTAssertTrue(view.gestureRecognizerShouldBegin(tap), "empty space with a handler")
        // Right of the last character of a line: empty as well.
        let end = TextViewFixtures.glyphs(of: "here.", in: view)
        aim(view, at: CGPoint(x: end.maxX + 40, y: end.midY), tap)
        XCTAssertTrue(view.gestureRecognizerShouldBegin(tap))

        let rule = try XCTUnwrap(view.attachmentViews.first)
        aim(view, at: CGPoint(x: rule.frame.midX, y: rule.frame.midY), tap)
        XCTAssertFalse(view.gestureRecognizerShouldBegin(tap), "inside an attachment view, handler or not")
    }

    func testS10_WhichRecognisersRunTogether() throws {
        let view = SelectableMarkdownTextView()
        let (tap, press) = try ownRecognisers(view)
        let otherTap = UITapGestureRecognizer()
        let otherPress = UILongPressGestureRecognizer()
        let pan = UIPanGestureRecognizer()

        XCTAssertTrue(view.gestureRecognizer(press, shouldRecognizeSimultaneouslyWith: pan))
        XCTAssertTrue(view.gestureRecognizer(press, shouldRecognizeSimultaneouslyWith: otherPress))
        XCTAssertTrue(view.gestureRecognizer(pan, shouldRecognizeSimultaneouslyWith: press))
        XCTAssertTrue(view.gestureRecognizer(tap, shouldRecognizeSimultaneouslyWith: press))
        XCTAssertTrue(view.gestureRecognizer(tap, shouldRecognizeSimultaneouslyWith: otherTap))
        XCTAssertFalse(view.gestureRecognizer(tap, shouldRecognizeSimultaneouslyWith: otherPress))
        XCTAssertFalse(view.gestureRecognizer(tap, shouldRecognizeSimultaneouslyWith: pan))
        XCTAssertFalse(view.gestureRecognizer(otherTap, shouldRecognizeSimultaneouslyWith: tap))
        XCTAssertFalse(view.gestureRecognizer(pan, shouldRecognizeSimultaneouslyWith: otherTap))

        XCTAssertTrue(view.gestureRecognizer(tap, shouldRequireFailureOf: otherPress))
        XCTAssertFalse(view.gestureRecognizer(tap, shouldRequireFailureOf: press), "never the tracker")
        XCTAssertFalse(view.gestureRecognizer(tap, shouldRequireFailureOf: otherTap))
        XCTAssertFalse(view.gestureRecognizer(tap, shouldRequireFailureOf: pan))
        XCTAssertFalse(view.gestureRecognizer(press, shouldRequireFailureOf: otherPress))
        XCTAssertFalse(view.gestureRecognizer(otherTap, shouldRequireFailureOf: otherPress))
    }

    // MARK: S11–S12 taps

    func testS11_ATapOnEmptySpaceReportsTheWindowPoint() {
        let host = window()
        let view = TextViewFixtures.hosted("Short line.\n\n---", in: host)
        view.frame.origin = CGPoint(x: 15, y: 40)
        var seen: [CGPoint] = []
        view.onTapBlank = { seen.append($0) }
        tap(at: CGPoint(x: 300, y: 500), in: view)
        XCTAssertEqual(seen, [CGPoint(x: 315, y: 540)])
        tap(at: CGPoint(x: 300, y: 500), in: view, state: .began)
        tap(at: CGPoint(x: 300, y: 500), in: view, state: .changed)
        XCTAssertEqual(seen.count, 1, "only when the tap ended")
        tap(at: middle(of: "Short", in: view), in: view)
        XCTAssertEqual(seen.count, 1, "text is not empty space")
        let rule = view.attachmentViews[0]
        tap(at: CGPoint(x: rule.frame.midX, y: rule.frame.midY), in: view)
        XCTAssertEqual(seen.count, 1, "inside an attachment view")
        view.onTapBlank = nil
        tap(at: CGPoint(x: 300, y: 500), in: view)
        XCTAssertEqual(view.subviews.filter { $0 is UILabel }.count, 0)
    }

    func testS12_ATapOnInlineCodeCopiesItAndShowsCopied() throws {
        let view = TextViewFixtures.hosted("Run `swift build` now and a [link](https://example.com).", in: window())
        UIPasteboard.general.string = "before"
        let before = view.subviews.count
        tap(at: middle(of: "Run", in: view), in: view)
        tap(at: middle(of: "link", in: view), in: view)
        XCTAssertEqual(UIPasteboard.general.string, "before", "plain text and links are not handled")
        XCTAssertEqual(view.subviews.count, before)

        tap(at: middle(of: "swift build", in: view), in: view)
        XCTAssertEqual(UIPasteboard.general.string, "swift build")
        XCTAssertEqual(view.subviews.count, before + 2)
        let highlight = view.subviews[before]
        let label = try XCTUnwrap(view.subviews[before + 1] as? UILabel)

        var marked = NSRange()
        _ = view.textStorage.attribute(NSAttributedString.Key("senkoInlineCodeText"),
                                       at: TextViewFixtures.index(of: "swift build", in: view), effectiveRange: &marked)
        XCTAssertEqual(marked, NSRange(location: 4, length: 13), "the code and the padding character on either side")
        let code = view.layoutManager.boundingRect(
            forGlyphRange: view.layoutManager.glyphRange(forCharacterRange: marked, actualCharacterRange: nil), in: view.textContainer)
        TextViewFixtures.assertRect(highlight.frame, code.minX - 2, code.minY - 1, code.width + 4, code.height + 2)
        XCTAssertEqual(highlight.backgroundColor, UIColor.systemBlue.withAlphaComponent(0.18))
        XCTAssertEqual(highlight.layer.cornerRadius, 4)
        XCTAssertFalse(highlight.isUserInteractionEnabled)

        XCTAssertEqual(label.text, "Copied")
        XCTAssertEqual(label.font, .systemFont(ofSize: 11, weight: .medium))
        XCTAssertEqual(label.textColor, .white)
        XCTAssertEqual(label.backgroundColor, UIColor.black.withAlphaComponent(0.75))
        XCTAssertEqual(label.textAlignment, .center)
        XCTAssertEqual(label.layer.cornerRadius, 4)
        XCTAssertTrue(label.clipsToBounds)
        let natural = UILabel()
        natural.text = "Copied"
        natural.font = .systemFont(ofSize: 11, weight: .medium)
        natural.sizeToFit()
        XCTAssertEqual(label.frame.width, natural.frame.width + 12, accuracy: 0.01)
        XCTAssertEqual(label.frame.height, natural.frame.height + 4, accuracy: 0.01)
        XCTAssertEqual(label.center.x, code.midX, accuracy: 0.01)
        XCTAssertEqual(label.center.y, code.minY - label.frame.height / 2 - 4, accuracy: 0.01)

        // Both are gone after the fade (0.8 s wait, 0.3 s fade).
        XCTAssertTrue(TextViewFixtures.spin(until: 3) { view.subviews.count == before })
        XCTAssertNil(label.superview)
        XCTAssertNil(highlight.superview)
    }

    func testS12_TheCopiedLabelStaysInsideTheViewSideways() throws {
        let view = TextViewFixtures.hosted("`ab` starts the line and this text runs on so that the next code sits at the far right `yz`", in: window())
        let before = view.subviews.count
        tap(at: middle(of: "ab", in: view), in: view)
        let left = try XCTUnwrap(view.subviews[before + 1] as? UILabel)
        XCTAssertEqual(left.frame.minX, 0, accuracy: 0.01)
        view.frame.size.width = 360
        let code = TextViewFixtures.glyphs(of: "yz", in: view)
        if code.midX > 340 {
            tap(at: middle(of: "yz", in: view), in: view)
            let right = try XCTUnwrap(view.subviews.last as? UILabel)
            XCTAssertEqual(right.frame.maxX, 360, accuracy: 0.01)
        }
    }

    // MARK: S13 touches

    func testS13_NoTouchGoesToSuper() {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        view.selectedRange = NSRange(location: 2, length: 4)
        view.touchesBegan([], with: nil)
        XCTAssertEqual(view.selectedRange, NSRange(location: 2, length: 4))
    }

    // MARK: S14 actions

    func testS14_WhichActionsAreAllowed() throws {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        for name in ["paste:", "cut:", "delete:", "_addShortcut:", "saveImage:", "copyIMAGE:", "_shareImage:"] {
            XCTAssertFalse(view.canPerformAction(NSSelectorFromString(name), withSender: nil), name)
        }
        let add = #selector(SelectableMarkdownTextView.addSelectionToChatInput(_:))
        XCTAssertFalse(view.canPerformAction(add, withSender: nil))
        view.selectedRange = NSRange(location: 0, length: 5)
        XCTAssertTrue(view.canPerformAction(add, withSender: nil))
        view.selectedRange = NSRange(location: 0, length: 0)

        view.onCopyScreenshot = {}
        let screenshot = try command("Copy Screenshot", in: view)
        view.onCopyScreenshot = nil
        for title in ["Copy Markdown", "Copy Rich Text"] {
            XCTAssertTrue(view.canPerformAction(try command(title, in: view), withSender: nil), title)
        }
        XCTAssertTrue(view.canPerformAction(screenshot, withSender: nil), "also without a callback")
        XCTAssertEqual(view.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil),
                       UITextView().canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil))
    }

    // MARK: S15–S19 copying

    private let rich = """
    Before the table.

    | A | B |
    |---|---|
    | 1 | 2 |

    Inline $x^2$ and

    $$y = 1$$

    After.
    """

    func testS17_CopyExpandsTablesAndFormulas() {
        let view = TextViewFixtures.hosted(rich, in: window())
        UIPasteboard.general.string = "before"
        view.copy(nil)
        XCTAssertEqual(UIPasteboard.general.string,
                       "Before the table.\n\u{2028}A\tB\n1\t2\u{2028}\nInline $x^2$ and\n$$y = 1$$\nAfter.")
        XCTAssertEqual(UIPasteboard.general.items.count, 1)
        XCTAssertEqual(UIPasteboard.general.types, ["public.utf8-plain-text"])
        XCTAssertNil(UIPasteboard.general.data(forPasteboardType: "public.rtf"), "plain text only")
    }

    func testS17_CopyTakesTheSelectionWhenThereIsOne() {
        let view = TextViewFixtures.hosted(rich, in: window())
        let start = TextViewFixtures.index(of: "the table.", in: view)
        let end = TextViewFixtures.index(of: "Inline", in: view) + 6
        view.selectedRange = NSRange(location: start, length: end - start)
        view.copy(nil)
        XCTAssertEqual(UIPasteboard.general.string, "the table.\n\u{2028}A\tB\n1\t2\u{2028}\nInline")
    }

    func testS15_InvisibleSpacersAreRemovedAndOtherAttachmentsStayAsTheirCharacter() {
        let view = TextViewFixtures.hosted("placeholder", in: window())
        let text = NSMutableAttributedString(string: "a\u{200B}b\u{200A}c ")
        text.append(TextViewFixtures.render("---"))
        view.attributedText = text
        view.copy(nil)
        XCTAssertEqual(UIPasteboard.general.string, "abc \u{FFFC}")
    }

    func testS16_AddToChatInputPostsTheSelectedTextAndResigns() {
        let rig = rig("placeholder")
        rig.window.makeKeyAndVisible()
        let view = rig.text
        let text = NSMutableAttributedString(string: "pick \u{200B}th\u{200A}is ")
        text.append(TextViewFixtures.render("---"))
        text.append(NSAttributedString(string: " end"))
        view.attributedText = text
        var notes: [Notification] = []
        let token = NotificationCenter.default.addObserver(forName: .chatInputAppendRequested, object: nil, queue: nil) {
            notes.append($0)
        }
        defer { NotificationCenter.default.removeObserver(token) }

        view.addSelectionToChatInput(nil)
        XCTAssertTrue(notes.isEmpty, "nothing selected")

        XCTAssertTrue(view.becomeFirstResponder())
        view.selectedRange = NSRange(location: 5, length: 9)
        view.updateSelectionState()
        view.addSelectionToChatInput(nil)
        XCTAssertEqual(notes.count, 1)
        XCTAssertNil(notes.first?.object)
        XCTAssertEqual(notes.first?.userInfo?["text"] as? String, "this \u{FFFC} ", "spacers removed, attachments not expanded")
        XCTAssertTrue((notes.first?.userInfo?["window"] as? UIWindow) === rig.window)
        XCTAssertFalse(view.isFirstResponder)
        XCTAssertFalse(rig.list.hasActiveTextSelection)
    }

    func testS18_CopyMarkdownRewritesTheFormulaDelimiters() throws {
        let view = TextViewFixtures.hosted("rendered text", in: window())
        view.rawMarkdown = #"**Bold** \(a\) and \[b\] and `\(c\)` $d$"#
        view.selectedRange = NSRange(location: 0, length: 4)
        view.perform(try command("Copy Markdown", in: view), with: nil)
        XCTAssertEqual(UIPasteboard.general.string, "**Bold** $a$ and $$b$$ and `$c$` $d$")
    }

    func testS19_CopyRichTextLeavesPlainTextOnThePasteboard() throws {
        let view = TextViewFixtures.hosted(rich, in: window())
        UIPasteboard.general.items = []
        view.perform(try command("Copy Rich Text", in: view), with: nil)
        XCTAssertEqual(UIPasteboard.general.string,
                       "Before the table.\n\u{2028}A\tB\n1\t2\u{2028}\nInline $x^2$ and\n$$y = 1$$\nAfter.")
        XCTAssertNil(UIPasteboard.general.data(forPasteboardType: "public.rtf"), "Known bugs 5: the second write replaces the first")
        XCTAssertEqual(UIPasteboard.general.types, ["public.utf8-plain-text"])
        XCTAssertEqual(UIPasteboard.general.items.count, 1)
        let start = TextViewFixtures.index(of: "After.", in: view)
        view.selectedRange = NSRange(location: start, length: 5)
        view.perform(try command("Copy Rich Text", in: view), with: nil)
        XCTAssertEqual(UIPasteboard.general.string, "After")
    }

    func testS19_ScreenshotAndReadingCallTheirCallbacks() throws {
        let view = TextViewFixtures.hosted(rich, in: window())
        var screenshots = 0, reads = 0
        var spoken: [String] = []
        view.onCopyScreenshot = { screenshots += 1 }
        view.onReadAloud = { reads += 1 }
        view.onSpeakText = { spoken.append($0) }
        let start = TextViewFixtures.index(of: "Inline", in: view)
        view.selectedRange = NSRange(location: start, length: view.textStorage.length - start)
        let screenshot = try command("Copy Screenshot", in: view)
        let readAll = try command("Read from Start", in: view)
        let readSelection = try command("Read Selection", in: view)

        view.perform(screenshot, with: nil)
        view.perform(readAll, with: nil)
        view.perform(readSelection, with: nil)
        XCTAssertEqual(screenshots, 1)
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(spoken, ["Inline $x^2$ and\n$$y = 1$$\nAfter."])

        view.selectedRange = NSRange(location: 0, length: 0)
        view.perform(readSelection, with: nil)
        XCTAssertEqual(spoken.count, 1, "nothing without a selection")
        view.onCopyScreenshot = nil
        view.onReadAloud = nil
        view.perform(screenshot, with: nil)
        view.perform(readAll, with: nil)
        XCTAssertEqual(screenshots, 1)
        XCTAssertEqual(reads, 1)
    }

    // MARK: S20 the edit menu

    func testS20_TheMenuWithoutASelectionOrCallbacks() {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        XCTAssertEqual(menu(of: view).steps, [
            .removed(UIMenu.Identifier.speech.rawValue),
            .insertedAfter(anchor: UIMenu.Identifier.standardEdit.rawValue, titles: ["Copy Markdown", "Copy Rich Text"]),
        ])
    }

    func testS20_TheFullMenuInOrder() throws {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        view.onCopyScreenshot = {}
        view.onReadAloud = {}
        view.onSpeakText = { _ in }
        view.selectedRange = NSRange(location: 0, length: 5)
        let built = menu(of: view)
        XCTAssertEqual(built.steps, [
            .removed(UIMenu.Identifier.speech.rawValue),
            .insertedAfter(anchor: UIMenu.Identifier.standardEdit.rawValue,
                           titles: ["Copy Markdown", "Copy Rich Text", "Copy Screenshot", "Read Selection", "Read from Start"]),
            .insertedAfter(anchor: UIMenu.Identifier.standardEdit.rawValue, titles: ["Add to Chat Input"]),
        ])
        for inserted in built.inserted {
            XCTAssertEqual(inserted.title, "")
            XCTAssertTrue(inserted.options.contains(.displayInline))
        }
        let symbols = ["text.quote", "doc.richtext", "camera.viewfinder", "speaker.wave.1", "speaker.wave.2", "text.insert"]
        XCTAssertEqual(built.commands.count, 6)
        for (command, symbol) in zip(built.commands, symbols) {
            XCTAssertEqual(command.image, UIImage(systemName: symbol), command.title)
            XCTAssertTrue(view.responds(to: command.action), command.title)
        }
        XCTAssertEqual(built.commands.last?.action, #selector(SelectableMarkdownTextView.addSelectionToChatInput(_:)))
    }

    func testS20_EachEntryHasItsOwnCondition() {
        let view = TextViewFixtures.hosted(paragraph, in: window())
        func titles() -> [[String]] {
            menu(of: view).inserted.map { $0.children.map(\.title) }
        }
        view.onSpeakText = { _ in }
        XCTAssertEqual(titles(), [["Copy Markdown", "Copy Rich Text"]], "Read Selection needs a selection too")
        view.selectedRange = NSRange(location: 0, length: 5)
        XCTAssertEqual(titles(), [["Copy Markdown", "Copy Rich Text", "Read Selection"], ["Add to Chat Input"]])
        view.onSpeakText = nil
        view.onReadAloud = {}
        XCTAssertEqual(titles(), [["Copy Markdown", "Copy Rich Text", "Read from Start"], ["Add to Chat Input"]])
        view.selectedRange = NSRange(location: 0, length: 0)
        view.onReadAloud = nil
        view.onCopyScreenshot = {}
        XCTAssertEqual(titles(), [["Copy Markdown", "Copy Rich Text", "Copy Screenshot"]])
    }

    // MARK: S21 hit testing

    func testS21_AttachmentViewsTakeTheTouchesInsideTheirFrames() throws {
        let view = TextViewFixtures.hosted("text\n\n```\ncode\n```", in: window())
        let code = try TextViewFixtures.view(of: CodeBlockAttachment.self, in: view)
        let hit = try XCTUnwrap(view.hitTest(CGPoint(x: code.frame.midX, y: code.frame.midY), with: nil))
        XCTAssertTrue(hit === code || hit.isDescendant(of: code))
        let above = try XCTUnwrap(view.hitTest(CGPoint(x: 5, y: 10), with: nil))
        XCTAssertFalse(above === code || above.isDescendant(of: code))
    }

    /// What the view reports to accessibility is UIKit's: none of these is overridden. (The values themselves
    /// depend on whether accessibility has been switched on in the process, so they are not compared.)
    func testS21_AccessibilityAndHitTestingAreUIKitsOwn() {
        let selectors = ["accessibilityElements", "isAccessibilityElement", "accessibilityLabel", "accessibilityValue",
                         "accessibilityTraits", "accessibilityElementCount", "hitTest:withEvent:", "pointInside:withEvent:"]
            .map(NSSelectorFromString)
        for selector in selectors {
            let own = class_getInstanceMethod(SelectableMarkdownTextView.self, selector)
            let inherited = class_getInstanceMethod(UITextView.self, selector)
            XCTAssertNotNil(inherited, "\(selector)")
            XCTAssertEqual(own, inherited, "\(selector) is overridden")
        }
        let view = TextViewFixtures.hosted("text\n\n---", in: window())
        XCTAssertNil(view.accessibilityIdentifier)
        XCTAssertNil(view.accessibilityLabel)
    }
}
