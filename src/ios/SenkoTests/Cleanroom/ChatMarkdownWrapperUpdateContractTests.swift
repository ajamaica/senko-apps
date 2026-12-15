import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Rules U and RF1 of `docs/cleanroom/ios/chat-markdown-wrapper.md`: what one update of the wrapper does to
/// the text view. Every test hosts the real wrapper and changes its inputs.
@MainActor
final class ChatMarkdownWrapperUpdateContractTests: XCTestCase {
    private var rigs: [WrapperRig] = []
    private var listRigs: [WrapperListRig] = []
    private var sessions: [String] = []

    override func tearDown() {
        StandInAppState.force(nil)
        SnapshotPhases.stop()
        rigs.forEach { $0.close() }
        listRigs.forEach { $0.close() }
        sessions.forEach { MediaFixtures.removeSession($0) }
        rigs = []
        listRigs = []
        sessions = []
        super.tearDown()
    }

    private func rig(_ markdown: String, width: CGFloat = 360, category: UIContentSizeCategory = .large,
                     configure: (WrapperInputs) -> Void = { _ in }) -> WrapperRig {
        let rig = WrapperRig(markdown, width: width, category: category, configure: configure)
        rigs.append(rig)
        return rig
    }

    private func listRig(_ markdown: String) -> WrapperListRig {
        let rig = WrapperListRig(markdown)
        listRigs.append(rig)
        return rig
    }

    private func session() -> String {
        let name = "wrapper-contract-" + UUID().uuidString
        sessions.append(name)
        return name
    }

    private let codeAndTable = "Intro\n\n```swift\nlet a = 1\n```\n\n| A | B |\n|---|---|\n| one | two |\n\nTail"
    private let codeOnly = "Intro\n\n```swift\nlet a = 1\n```\n\nTail"

    private func edit(_ location: Int, _ length: Int, _ delta: Int) -> StorageEditLog.Edit {
        StorageEditLog.Edit(characters: true, location: location, length: length, delta: delta)
    }

    /// The foreground colour of every character, as runs of "<location>+<length> <r g b a>".
    private func colours(_ view: UITextView) -> [String] {
        var runs: [String] = []
        let storage = view.textStorage
        storage.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            let parts = (value as? UIColor)?.resolvedColor(with: view.traitCollection).cgColor.components ?? []
            runs.append("\(range.location)+\(range.length) " + parts.map { String(format: "%.2f", $0) }.joined(separator: " "))
        }
        return runs
    }

    // MARK: U1, U3 every update, unchanged text

    func testU1_EveryUpdateHandsOverTheCallbacksAndTheLinkAction() throws {
        var log: [String] = []
        let rig = rig("Hello") {
            $0.onTapBlank = { _ in log.append("tap 1") }
            $0.onCopyScreenshot = { log.append("shot 1") }
            $0.onReadAloud = { log.append("read 1") }
            $0.onSpeakText = { log.append("speak 1 " + $0) }
        }
        let view = rig.textView
        view.onTapBlank?(.zero); view.onCopyScreenshot?(); view.onReadAloud?(); view.onSpeakText?("x")
        try XCTUnwrap(rig.coordinator.openURL)(XCTUnwrap(URL(string: "https://example.com/a")))
        XCTAssertEqual(log, ["tap 1", "shot 1", "read 1", "speak 1 x"])
        XCTAssertEqual(rig.inputs.opened, ["first https://example.com/a"])

        // The text is the same; only the callbacks and the environment's action are new.
        rig.watchEdits()
        rig.set {
            $0.onTapBlank = { _ in log.append("tap 2") }
            $0.onCopyScreenshot = nil
            $0.onReadAloud = { log.append("read 2") }
            $0.onSpeakText = { log.append("speak 2 " + $0) }
            $0.linkTag = "second"
        }
        XCTAssertTrue(rig.textView === view)
        log = []
        view.onTapBlank?(.zero); view.onReadAloud?(); view.onSpeakText?("y")
        XCTAssertNil(view.onCopyScreenshot, "a callback that became nil is handed over as nil")
        try XCTUnwrap(rig.coordinator.openURL)(XCTUnwrap(URL(string: "https://example.com/b")))
        XCTAssertEqual(log, ["tap 2", "read 2", "speak 2 y"])
        XCTAssertEqual(rig.inputs.opened.last, "second https://example.com/b")
        XCTAssertEqual(rig.edits.edits, [])
    }

    func testU3_UnchangedTextRendersNothingAndReportsNothing() throws {
        let hosted = listRig(codeAndTable)
        let rig = hosted.rig
        rig.settle(0.3)
        let view = rig.textView
        let table = try XCTUnwrap(rig.attachments(TableAttachment.self).first)
        let tableView = try XCTUnwrap(rig.view(for: table))
        let height = view.lastComputedHeight
        let invalidations = hosted.layout.invalidations
        rig.watchEdits()
        SnapshotPhases.start()

        rig.updateAgain()
        rig.updateAgain()

        XCTAssertEqual(rig.edits.edits, [], "no character and no attribute edit")
        XCTAssertTrue(rig.view(for: table) === tableView, "no attachment pass ran")
        XCTAssertEqual(view.rawMarkdown, codeAndTable)
        XCTAssertEqual(view.lastComputedHeight, height)
        XCTAssertEqual(hosted.layout.invalidations, invalidations)
        XCTAssertEqual(SnapshotPhases.recorded.filter { $0.hasPrefix("afterUpdateUIView") }, [])
        XCTAssertFalse(view.hasScheduledRecoveryForCurrentContent)
    }

    func testU3_UnchangedTextWithViewsMissingSchedulesOnePassPerRenderedContent() throws {
        let rig = rig(codeOnly)
        rig.settle(0.3)
        let view = rig.textView
        XCTAssertEqual(view.attachmentViews.count, 1)
        XCTAssertFalse(view.hasScheduledRecoveryForCurrentContent)

        view.clearAllAttachmentViews()
        XCTAssertTrue(view.needsAttachmentRecovery)
        rig.updateAgain()
        XCTAssertTrue(view.hasScheduledRecoveryForCurrentContent)
        XCTAssertEqual(view.attachmentViews.count, 1, "the pass ran on a later main-queue turn")
        XCTAssertTrue(view.attachmentViews.first?.superview === view)

        // Scheduled once for this content: losing the views again is not repaired by a further update.
        view.clearAllAttachmentViews()
        rig.updateAgain()
        XCTAssertEqual(view.attachmentViews.count, 0)
        XCTAssertTrue(view.hasScheduledRecoveryForCurrentContent)

        // A render clears the mark (U11), so the next unchanged update repairs again.
        rig.set { $0.markdown = self.codeOnly + " more" }
        XCTAssertFalse(view.hasScheduledRecoveryForCurrentContent)
        view.clearAllAttachmentViews()
        rig.updateAgain()
        XCTAssertEqual(view.attachmentViews.count, 1)
    }

    // MARK: U10, U11, U13 putting the text in

    func testU10_TextAddedAtTheEndIsAppendedInPlaceAndThePassIsSkipped() throws {
        let rig = rig(codeAndTable)
        rig.settle(0.3)
        let view = rig.textView
        let code = try XCTUnwrap(rig.attachments(CodeBlockAttachment.self).first)
        let table = try XCTUnwrap(rig.attachments(TableAttachment.self).first)
        let codeView = try XCTUnwrap(rig.view(for: code))
        let tableView = try XCTUnwrap(rig.view(for: table))
        let before = view.textStorage.length
        XCTAssertEqual(before, 16)
        rig.watchEdits()

        rig.set { $0.markdown = self.codeAndTable + " more" }

        XCTAssertEqual(rig.edits.characterEdits, [edit(16, 5, 5)], "one edit: five characters put in at the old end")
        XCTAssertTrue(rig.shownText.hasSuffix("Tail more"))
        XCTAssertTrue(rig.attachments(CodeBlockAttachment.self).first === code)
        XCTAssertTrue(rig.attachments(TableAttachment.self).first === table)
        XCTAssertTrue(rig.view(for: code) === codeView)
        XCTAssertTrue(rig.view(for: table) === tableView,
                      "a pass that runs replaces a table's view; the same view means the pass was skipped")
        XCTAssertEqual(view.rawMarkdown, codeAndTable + " more")
    }

    func testU13_AnAttachmentInTheAppendedTextRunsThePass() throws {
        let rig = rig(codeAndTable)
        rig.settle(0.8)
        let view = rig.textView
        let table = try XCTUnwrap(rig.attachments(TableAttachment.self).first)
        let tableView = try XCTUnwrap(rig.view(for: table))
        rig.watchEdits()

        // An inline formula in the same paragraph: the shown text is still a beginning of the new one.
        rig.set { $0.markdown = self.codeAndTable + " and $a^2$ done" }

        XCTAssertEqual(rig.edits.characterEdits, [edit(16, 11, 11)], "still appended in place")
        XCTAssertEqual(rig.attachments(MathAttachment.self).count, 1)
        XCTAssertEqual(view.attachmentViews.count, 3, "the new attachment got its view in the same update")
        XCTAssertFalse(rig.view(for: table) === tableView, "the pass ran over every attachment")
    }

    func testU10_RenderedTextThatIsNotAnExtensionIsSetWhole() throws {
        let rig = rig("Intro\n\n```swift\nlet a = 1\n```\n\nSome **bo")
        rig.settle(0.8)
        let view = rig.textView
        let code = try XCTUnwrap(rig.attachments(CodeBlockAttachment.self).first)
        let codeView = try XCTUnwrap(rig.view(for: code))
        XCTAssertTrue(rig.shownText.hasSuffix("Some **bo"))
        let before = view.textStorage.length
        rig.watchEdits()

        // The markdown only grew, but the rendered text lost its two asterisks.
        rig.set { $0.markdown = "Intro\n\n```swift\nlet a = 1\n```\n\nSome **bold** x" }

        XCTAssertEqual(before, 17)
        XCTAssertTrue(rig.shownText.hasSuffix("Some bold x"))
        XCTAssertEqual(rig.edits.characterEdits, [edit(0, 19, 2)], "the whole text was set again")
        XCTAssertTrue(rig.attachments(CodeBlockAttachment.self).first === code, "the renderer handed out the same code block")
        XCTAssertTrue(rig.view(for: code) === codeView, "and the pass kept its view")
    }

    func testU10_ASecondParagraphChangesTheFirstOnesStyleSoTheTextIsSetWhole() {
        let rig = rig("Hello world.")
        rig.settle(0.8)
        rig.watchEdits()
        rig.set { $0.markdown = "Hello world.\n\nSecond" }
        XCTAssertEqual(rig.shownText, "Hello world.\nSecond")
        XCTAssertEqual(rig.edits.characterEdits, [edit(0, 19, 7)])
    }

    func testU10_FontFallbackInTheShownTextDoesNotStopTheAppend() {
        let rig = rig("你好，世界")
        rig.settle(0.8)
        let storage = rig.textView.textStorage
        XCTAssertNotNil(storage.attribute(NSAttributedString.Key("NSOriginalFont"), at: 0, effectiveRange: nil),
                        "laid-out Chinese text carries the font it fell back from")
        rig.watchEdits()
        rig.set { $0.markdown = "你好，世界和平" }
        XCTAssertEqual(rig.shownText, "你好，世界和平")
        XCTAssertEqual(rig.edits.characterEdits, [edit(5, 2, 2)])
    }

    func testU10_ARunThatStartsInTextStillFadingSetsTheWholeTextAndASettledOneDoesNot() {
        // "Second" starts a new attribute run at 13. While its first character is still fading its colour differs
        // from the fresh render's, so the next chunk cannot be appended in place.
        let rig = rig("Hello world.")
        rig.settle(0.8)
        rig.show("Hello world.\n\nSecond", until: "Hello world.\nSecond")
        rig.watchEdits()
        rig.show("Hello world.\n\nSecond para", until: "Hello world.\nSecond para")
        XCTAssertEqual(rig.edits.characterEdits, [edit(0, 24, 5)], "replaced whole while the run's start was fading")

        // Once the fade has run out the same kind of chunk is appended in place.
        rig.settle(0.9)
        rig.edits.reset()
        rig.show("Hello world.\n\nSecond paragraph", until: "Hello world.\nSecond paragraph")
        XCTAssertEqual(rig.edits.characterEdits, [edit(24, 5, 5)])
    }

    func testU11_AppendedTextStartsTransparentAndEndsAtItsOwnColours() {
        let rig = rig("Hello")
        rig.settle(0.8)
        let settled = colours(rig.textView)
        rig.watchEdits()

        rig.show("Hello there world", until: "Hello there world")

        XCTAssertEqual(rig.edits.characterEdits, [edit(5, 12, 12)])
        let fade = rig.edits.edits.dropFirst().first
        XCTAssertEqual(fade, StorageEditLog.Edit(characters: false, location: 5, length: 12, delta: 0),
                       "right after the append, the appended range and nothing before it has its colour changed")
        XCTAssertEqual(rig.edits.fadedAlphas.first, 0)
        rig.settle(0.9)
        XCTAssertEqual(colours(rig.textView).count, settled.count, "one colour again")
        XCTAssertEqual(colours(rig.textView).first?.hasSuffix(" 1.00"), true)
        XCTAssertEqual(colours(rig.textView).first?.hasPrefix("0+17 "), true)
    }

    func testU11_TheFirstTextOfAViewDoesNotFade() {
        let rig = rig("Hello")
        rig.watchEdits()
        rig.settle(0.3)
        XCTAssertEqual(rig.edits.edits, [])
        XCTAssertEqual(colours(rig.textView).first?.hasSuffix(" 1.00"), true)
    }

    func testU10_AnAppendInPlaceKeepsTheSelectionAndSettingTheWholeTextLeavesTheCaretAtTheEnd() {
        let rig = rig("Hello world.")
        rig.settle(0.8)
        let view = rig.textView
        view.selectedRange = NSRange(location: 2, length: 5)
        rig.set { $0.markdown = "Hello world. More" }
        XCTAssertEqual(view.selectedRange, NSRange(location: 2, length: 5))

        // A second paragraph sets the whole text. The wrapper does not put the selection back.
        rig.set { $0.markdown = "Hello world. More\n\nSecond" }
        XCTAssertEqual(rig.shownText, "Hello world. More\nSecond")
        XCTAssertEqual(view.selectedRange, NSRange(location: 24, length: 0))
    }

    // MARK: U11–U14 after the text is in

    func testU11_ARenderRecordsTheMarkdownAndClearsTheRecoveryMark() {
        let rig = rig("One")
        let view = rig.textView
        XCTAssertEqual(view.rawMarkdown, "One")
        view.hasScheduledRecoveryForCurrentContent = true
        rig.set { $0.markdown = "One **two**" }
        XCTAssertEqual(view.rawMarkdown, "One **two**", "the markdown as given, not the rendered text")
        XCTAssertEqual(rig.shownText, "One two")
        XCTAssertFalse(view.hasScheduledRecoveryForCurrentContent)
    }

    func testU11_ATableChangedInPlaceIsLaidOutAgainInTheSameUpdate() throws {
        let head = "| A | B |\n|---|---|\n"
        let rig = rig(head + "| one | two |\n")
        rig.settle(0.3)
        let table = try XCTUnwrap(rig.attachments(TableAttachment.self).first)
        XCTAssertEqual(try XCTUnwrap(rig.view(for: table)).frame.height, 72)
        let generation = table.contentGeneration

        rig.set { $0.markdown = head + "| one | two |\n| three | four |\n" }
        rig.settle(0.3)

        XCTAssertTrue(rig.attachments(TableAttachment.self).first === table, "the same table object, changed in place")
        XCTAssertEqual(table.contentGeneration, generation + 1)
        XCTAssertFalse(table.needsLayoutInvalidation, "the wrapper used the mark up")
        XCTAssertEqual(try XCTUnwrap(rig.view(for: table)).frame.height, 108)
        XCTAssertEqual(try TextViewFixtures.box(of: TableAttachment.self, in: rig.textView).height, 110, accuracy: 0.01,
                       "the text system reserves the new height")
        XCTAssertEqual(rig.textView.lastComputedHeight, 118.33, accuracy: 0.01)
        XCTAssertEqual(rig.size.height, 118.33, accuracy: 0.01)
    }

    func testU12_OneHeightReportPerRenderThatChangesTheHeightAndNoneOtherwise() {
        let hosted = listRig("Hello")
        let rig = hosted.rig
        rig.settle(0.3)
        XCTAssertEqual(hosted.layout.invalidations, 0)
        XCTAssertEqual(rig.textView.lastComputedHeight, 29)

        // Same line: a render, but the height moved by less than a point.
        rig.set { $0.markdown = "Hello there" }
        rig.settle(0.7)
        XCTAssertEqual(hosted.layout.invalidations, 0)

        var text = "Hello there"
        let heights: [CGFloat] = [52, 100.33, 124.33, 172.33]
        for (index, expected) in heights.enumerated() {
            text += " and a few more words that will make this line wrap around number \(index)."
            rig.set { $0.markdown = text }
            rig.settle(0.7)
            XCTAssertEqual(hosted.layout.invalidations, index + 1, "exactly one report for chunk \(index)")
            XCTAssertEqual(rig.textView.lastComputedHeight, expected, accuracy: 0.01, "chunk \(index)")
            XCTAssertEqual(rig.fittedHeight, expected, accuracy: 0.01, "chunk \(index)")
            XCTAssertEqual(rig.size.height, expected, accuracy: 0.01, "chunk \(index)")
            XCTAssertEqual(rig.coordinator.cachedSizes, [360: rig.textView.lastComputedHeight], "chunk \(index)")
            XCTAssertEqual(rig.coordinator.cachedSizeMarkdownCount, (text as NSString).length, "chunk \(index)")
        }

        rig.updateAgain()
        XCTAssertEqual(hosted.layout.invalidations, heights.count, "an update without a render reports nothing")
    }

    func testU13_AViewRenderedBeforeItHasAWidthStillGetsItsAttachmentViews() throws {
        let rig = rig(codeAndTable)
        rig.settle(0.3)
        let view = rig.textView
        XCTAssertEqual(view.attachmentViews.count, 2)
        XCTAssertTrue(view.attachmentViews.allSatisfy { $0.superview === view })
        TextViewFixtures.assertRect(view.attachmentViews[0].frame, 0, 36.06, 360, 66.67, accuracy: 0.05)
        TextViewFixtures.assertRect(view.attachmentViews[1].frame, 0, 112.73, 359, 72, accuracy: 0.05)
        XCTAssertFalse(view.needsAttachmentRecovery)
    }

    func testU14_TheContainerHeightIsUnlimitedAfterEveryRender() {
        let rig = rig("Hello")
        XCTAssertEqual(rig.textView.textContainer.size, CGSize(width: 360, height: 10_000_000))
        rig.textView.textContainer.size.height = 50
        rig.set { $0.markdown = "Hello again" }
        XCTAssertEqual(rig.textView.textContainer.size, CGSize(width: 360, height: 10_000_000))
    }

    // MARK: U15–U17, U6 rewrites, reused views, skipped renders

    func testU15_ARewriteDropsCodeObjectsAndAllViewsButKeepsTheTableObject() throws {
        let rig = rig(codeAndTable)
        rig.settle(0.8)
        let code = try XCTUnwrap(rig.attachments(CodeBlockAttachment.self).first)
        let table = try XCTUnwrap(rig.attachments(TableAttachment.self).first)
        let codeView = try XCTUnwrap(rig.view(for: code))
        let tableView = try XCTUnwrap(rig.view(for: table))
        rig.watchEdits()

        rig.set { $0.markdown = self.codeAndTable.replacingOccurrences(of: "Intro", with: "Start") }
        rig.settle(0.3)

        XCTAssertEqual(rig.edits.characterEdits, [edit(0, 16, 0)])
        let newCode = try XCTUnwrap(rig.attachments(CodeBlockAttachment.self).first)
        XCTAssertFalse(newCode === code, "the renderer's code blocks were dropped, so this is a new object")
        XCTAssertTrue(rig.coordinator.renderer.codeBlockAttachmentCache.values.contains { $0 === newCode })
        XCTAssertFalse(try XCTUnwrap(rig.view(for: newCode)) === codeView)
        XCTAssertNil(codeView.superview)
        XCTAssertTrue(rig.attachments(TableAttachment.self).first === table, "tables are not dropped")
        XCTAssertFalse(try XCTUnwrap(rig.view(for: table)) === tableView)
        XCTAssertNil(tableView.superview)
    }

    func testU15_ARewriteEmptiesFiveOfTheRenderersStoresAndLeavesTheTableStores() throws {
        let rig = rig("Plain start")
        let renderer = rig.coordinator.renderer
        let theme = renderer.theme
        func fill() {
            renderer.imageAttachmentCache["kept?"] = ImageAttachment(source: "https://example.com/a.png", theme: theme)
            renderer.videoAttachmentCache["kept?"] = VideoAttachment(source: "https://example.com/a.mp4", theme: theme)
            renderer.audioAttachmentCache["kept?"] = AudioAttachment(source: "https://example.com/a.mp3", theme: theme)
            renderer.mathAttachmentCache["kept?"] = MathAttachment(latex: "x", isBlock: false, theme: theme)
            renderer.codeBlockAttachmentCache[99] = CodeBlockAttachment(code: "x", language: nil, theme: theme)
            renderer.codeBlockContentHashes[99] = 7
            renderer.tableAttachmentCache[99] = TableAttachment(alignments: [], rows: [], theme: theme)
            renderer.tableAttachmentLRU = [99]
            renderer.richAttachmentCache["kept?"] = HostedCardAttachment(language: "senko-test", cardHeight: 10)
        }
        func counts() -> [Int] {
            [renderer.imageAttachmentCache.count, renderer.videoAttachmentCache.count, renderer.audioAttachmentCache.count,
             renderer.mathAttachmentCache.count, renderer.codeBlockAttachmentCache.count, renderer.codeBlockContentHashes.count,
             renderer.tableAttachmentCache.count, renderer.tableAttachmentLRU.count, renderer.richAttachmentCache.count]
        }

        // Text added at the end: nothing is emptied.
        fill()
        rig.set { $0.markdown = "Plain start, going on" }
        XCTAssertEqual(counts(), [1, 1, 1, 1, 1, 1, 1, 1, 1])

        // A rewrite: pictures, videos, sounds, formulas, code blocks and the code hashes go; tables and cards stay.
        rig.set { $0.markdown = "Another start" }
        XCTAssertEqual(counts(), [0, 0, 0, 0, 0, 0, 1, 1, 1])

        // The first render under an id has no earlier id to differ from: still a rewrite.
        fill()
        rig.set { $0.blockId = UUID(); $0.markdown = "First block" }
        XCTAssertEqual(counts(), [0, 0, 0, 0, 0, 0, 1, 1, 1])

        // Different content under another id: nothing is emptied.
        fill()
        rig.set { $0.blockId = UUID(); $0.markdown = "Second block" }
        XCTAssertEqual(counts(), [1, 1, 1, 1, 1, 1, 1, 1, 1])
    }

    func testU15_AChunkThatEndsInsideACharacterCountsAsARewrite() throws {
        // Kept bug 11: "starts with" goes by whole characters. The first chunk ends after KA; the next one adds
        // the vowel sign that joins it into one character, so the new text does not "start with" the old one.
        let start = "Intro\n\n```swift\nlet a = 1\n```\n\nTail \u{0915}"
        let rig = rig(start)
        rig.settle(0.8)
        let renderer = rig.coordinator.renderer
        let code = try XCTUnwrap(rig.attachments(CodeBlockAttachment.self).first)
        let codeView = try XCTUnwrap(rig.view(for: code))
        renderer.mathAttachmentCache["kept?"] = MathAttachment(latex: "x", isBlock: false, theme: renderer.theme)

        rig.set { $0.markdown = start + "\u{093F}" }
        rig.settle(0.3)

        XCTAssertTrue(rig.shownText.hasSuffix("Tail \u{0915}\u{093F}"))
        XCTAssertNil(renderer.mathAttachmentCache["kept?"], "the renderer's stores were emptied")
        let newCode = try XCTUnwrap(rig.attachments(CodeBlockAttachment.self).first)
        XCTAssertFalse(newCode === code, "so the code block is a new object")
        XCTAssertFalse(try XCTUnwrap(rig.view(for: newCode)) === codeView, "with a new view")

        // A chunk that ends between two characters is an ordinary append.
        rig.settle(0.8)
        let kept = try XCTUnwrap(rig.view(for: newCode))
        renderer.mathAttachmentCache["kept?"] = MathAttachment(latex: "x", isBlock: false, theme: renderer.theme)
        rig.set { $0.markdown = start + "\u{093F} more" }
        XCTAssertNotNil(renderer.mathAttachmentCache["kept?"])
        XCTAssertTrue(rig.view(for: newCode) === kept)
    }

    func testU16_ADifferentContentIdClearsTheViewsButKeepsTheRendererAndItsObjects() throws {
        let message = UUID()
        let first = UUID()
        let rig = rig(codeAndTable) { $0.messageId = message; $0.blockId = first }
        rig.settle(0.8)
        let renderer = rig.coordinator.renderer
        let code = try XCTUnwrap(rig.attachments(CodeBlockAttachment.self).first)
        let codeView = try XCTUnwrap(rig.view(for: code))
        rig.watchEdits()

        // Other text that is not an extension of the old one, under another block id.
        rig.set { $0.blockId = UUID(); $0.markdown = "Different\n\n```swift\nlet a = 1\n```\n\nEnd" }
        rig.settle(0.3)

        XCTAssertTrue(rig.coordinator.renderer === renderer, "the renderer is chosen once, when the coordinator is made")
        XCTAssertTrue(rig.attachments(CodeBlockAttachment.self).first === code,
                      "the renderer still had the code block with this index and code")
        XCTAssertFalse(try XCTUnwrap(rig.view(for: code)) === codeView, "every view was removed first")
        XCTAssertNil(codeView.superview)
        XCTAssertEqual(rig.textView.attachmentViews.count, 1)
        XCTAssertEqual(rig.shownText.hasPrefix("Different"), true)
    }

    func testU16_WithoutIdsATextThatIsNotAnExtensionIsARewrite() throws {
        let rig = rig(codeOnly)
        rig.settle(0.8)
        let code = try XCTUnwrap(rig.attachments(CodeBlockAttachment.self).first)
        rig.set { $0.markdown = "Different\n\n```swift\nlet a = 1\n```\n\nEnd" }
        rig.settle(0.3)
        XCTAssertFalse(rig.attachments(CodeBlockAttachment.self).first === code)
    }

    func testU17_TheContentIdIsOnlyRecordedByARenderAndClearedViewsAreNotRebuiltByAPlainAppend() throws {
        let first = UUID()
        let second = UUID()
        let rig = rig(codeOnly) { $0.blockId = first }
        rig.settle(0.8)
        let view = rig.textView
        let code = try XCTUnwrap(rig.attachments(CodeBlockAttachment.self).first)
        let codeView = try XCTUnwrap(rig.view(for: code))
        rig.watchEdits()

        // Same text under another id: no render, so the id is not taken note of.
        rig.set { $0.blockId = second }
        XCTAssertEqual(rig.edits.edits, [])
        XCTAssertTrue(rig.view(for: code) === codeView)

        // The next render, still under the second id, sees "first, now second": different content, so the views
        // are removed. The text is appended in place without an attachment in the added part, so the pass is
        // skipped (U13) and nothing builds the views again. Kept bug 4.
        rig.set { $0.markdown = self.codeOnly + " more" }
        rig.settle(0.3)
        XCTAssertEqual(rig.edits.characterEdits, [edit(12, 5, 5)])
        XCTAssertTrue(rig.attachments(CodeBlockAttachment.self).first === code)
        XCTAssertNil(codeView.superview)
        XCTAssertEqual(view.attachmentViews.count, 0)
        XCTAssertTrue(view.needsAttachmentRecovery)

        // The next update with unchanged text repairs it (U3).
        rig.updateAgain()
        let rebuilt = try XCTUnwrap(rig.view(for: code))
        XCTAssertFalse(rebuilt === codeView)

        // And an append under the id the last render saw keeps the views (U13).
        rig.settle(0.8)
        rig.set { $0.markdown = self.codeOnly + " more words" }
        XCTAssertTrue(rig.view(for: code) === rebuilt)
    }

    func testU6_TheSameCachedBlocksSkipTheRenderWhateverTheMarkdownSays() throws {
        let blocks = MarkdownContent(codeOnly)
        let rig = rig(codeOnly) { $0.cachedContent = blocks }
        rig.settle(0.8)
        let view = rig.textView
        let code = try XCTUnwrap(rig.attachments(CodeBlockAttachment.self).first)
        let codeView = try XCTUnwrap(rig.view(for: code))
        XCTAssertTrue(rig.coordinator.renderer.codeBlockAttachmentCache.values.contains { $0 === code })
        rig.watchEdits()
        SnapshotPhases.start()

        // Not an extension of the old markdown: the rewrite steps run, then the render is skipped.
        rig.set { $0.markdown = "Other words entirely" }
        rig.settle(0.3)

        XCTAssertEqual(rig.edits.edits, [], "the text was not touched")
        XCTAssertEqual(rig.shownText.hasPrefix("Intro"), true)
        XCTAssertEqual(view.rawMarkdown, codeOnly, "and the recorded markdown is still the old one")
        XCTAssertEqual(SnapshotPhases.recorded.filter { $0.hasPrefix("afterUpdateUIView") }, [])
        XCTAssertTrue(rig.attachments(CodeBlockAttachment.self).first === code)
        XCTAssertFalse(rig.coordinator.renderer.codeBlockAttachmentCache.values.contains { $0 === code },
                       "the rewrite had already emptied the renderer's code blocks")
        let rebuilt = try XCTUnwrap(rig.view(for: code), "the skip still runs an attachment pass")
        XCTAssertFalse(rebuilt === codeView, "after the rewrite had removed the views")
        XCTAssertTrue(rebuilt.superview === view)
    }

    func testU6_ADifferentContentIdDefeatsTheSkip() {
        let blocks = MarkdownContent("Fixed blocks")
        let rig = rig("Fixed blocks") { $0.cachedContent = blocks; $0.blockId = UUID() }
        rig.settle(0.3)
        SnapshotPhases.start()
        rig.set { $0.markdown = "Fixed blocks, seen again"; $0.blockId = UUID() }
        XCTAssertEqual(SnapshotPhases.recorded.filter { $0.hasPrefix("afterUpdateUIView") }, ["afterUpdateUIView shown"],
                       "rendered again, from the cached blocks")
        XCTAssertEqual(rig.shownText, "Fixed blocks")
        XCTAssertEqual(rig.textView.rawMarkdown, "Fixed blocks, seen again")

        // Under the same id the same step is skipped.
        SnapshotPhases.clear()
        rig.set { $0.markdown = "Fixed blocks, seen a third time" }
        XCTAssertEqual(SnapshotPhases.recorded.filter { $0.hasPrefix("afterUpdateUIView") }, [])
        XCTAssertEqual(rig.textView.rawMarkdown, "Fixed blocks, seen again")
    }

    // MARK: U8, U3 what is shown

    func testU8_WhileStreamingAnUnfinishedLastTableRowIsShownAsPlainText() throws {
        let markdown = "| A | B |\n|---|---|\n| one | two |"
        let rig = rig(markdown)
        rig.settle(0.3)
        XCTAssertEqual(rig.shownText, "\u{2028}\u{FFFC}\u{2028}| one | two |")
        let table = try XCTUnwrap(rig.attachments(TableAttachment.self).first)
        XCTAssertEqual(try XCTUnwrap(rig.view(for: table)).frame.height, 36, "a table of the header row only")
        let attributes = rig.textView.textStorage.attributes(at: 3, effectiveRange: nil)
        XCTAssertNil(attributes[NSAttributedString.Key("Senko.messageFontSize")], "not part of the rendered blocks")
        XCTAssertEqual(attributes[.font] as? UIFont, UIFont.systemFont(ofSize: rig.fontSettings.scaledMessage(16.5)))
        XCTAssertEqual(attributes[.foregroundColor] as? UIColor, UIColor.label)
        XCTAssertEqual(rig.size.height, 66, accuracy: 0.01)

        // The row's line break arrives: now it is a row.
        rig.set { $0.markdown = markdown + "\n" }
        rig.settle(0.3)
        XCTAssertEqual(rig.shownText, "\u{2028}\u{FFFC}\u{2028}")
        XCTAssertEqual(try XCTUnwrap(rig.view(for: table)).frame.height, 72)
    }

    func testU8_FinalisedContentIsRenderedFromTheCachedBlocksWithoutSplitting() throws {
        let markdown = "| A | B |\n|---|---|\n| one | two |"
        let rig = rig(markdown) { $0.cachedContent = MarkdownContent(markdown) }
        rig.settle(0.3)
        XCTAssertEqual(rig.shownText, "\u{2028}\u{FFFC}\u{2028}")
        let table = try XCTUnwrap(rig.attachments(TableAttachment.self).first)
        XCTAssertEqual(try XCTUnwrap(rig.view(for: table)).frame.height, 72)
        XCTAssertEqual(rig.size.height, 82.33, accuracy: 0.01)

        // What is shown is the cached blocks, not the markdown.
        let other = self.rig("Markdown says this") { $0.cachedContent = MarkdownContent("Blocks say that") }
        XCTAssertEqual(other.shownText, "Blocks say that")
        XCTAssertEqual(other.textView.rawMarkdown, "Markdown says this")
    }

    func testU3_FinalisingWithTheSameMarkdownChangesNothing() throws {
        let markdown = "| A | B |\n|---|---|\n| one | two |"
        let rig = rig(markdown)
        rig.settle(0.3)
        rig.watchEdits()
        rig.set { $0.cachedContent = MarkdownContent(markdown) }
        rig.set { $0.cachedAttributedString = renderMarkdownBlocks(MarkdownContent(markdown).blocks) }
        rig.settle(0.3)
        XCTAssertEqual(rig.edits.edits, [])
        XCTAssertEqual(rig.shownText, "\u{2028}\u{FFFC}\u{2028}| one | two |", "the last row is still plain text")
        XCTAssertEqual(rig.size.height, 66, accuracy: 0.01)
    }

    func testU8_APrebuiltStringIsShownAsItIsWithItsOwnAttachments() throws {
        let prebuilt = renderMarkdownBlocks(MarkdownContent(codeOnly).blocks)
        var prebuiltCode: NSTextAttachment?
        prebuilt.enumerateAttribute(.attachment, in: NSRange(location: 0, length: prebuilt.length)) { value, _, _ in
            if let found = value as? CodeBlockAttachment { prebuiltCode = found }
        }
        let rig = rig("Markdown that is not what the prebuilt string says") { $0.cachedAttributedString = prebuilt }
        rig.settle(0.3)
        XCTAssertEqual(rig.shownText, prebuilt.string)
        XCTAssertTrue(rig.attachments(CodeBlockAttachment.self).first === prebuiltCode)
        XCTAssertNotNil(rig.view(for: try XCTUnwrap(prebuiltCode)))
        XCTAssertTrue(rig.coordinator.renderer.codeBlockAttachmentCache.isEmpty, "the coordinator's renderer was not used")
        XCTAssertEqual(rig.textView.rawMarkdown, "Markdown that is not what the prebuilt string says")
    }

    func testU8_APrebuiltStringThatHoldsATableOrAnotherFontSizeIsNotUsed() throws {
        let markdown = "T\n\n| A | B |\n|---|---|\n| one | two |\n"
        let prebuilt = renderMarkdownBlocks(MarkdownContent(markdown).blocks)
        var prebuiltTable: NSTextAttachment?
        prebuilt.enumerateAttribute(.attachment, in: NSRange(location: 0, length: prebuilt.length)) { value, _, _ in
            if let found = value as? TableAttachment { prebuiltTable = found }
        }
        XCTAssertNotNil(prebuiltTable)
        let rig = rig(markdown) { $0.cachedAttributedString = prebuilt }
        rig.settle(0.3)
        let shown = try XCTUnwrap(rig.attachments(TableAttachment.self).first)
        XCTAssertFalse(shown === prebuiltTable)
        XCTAssertTrue(rig.coordinator.renderer.tableAttachmentCache.values.contains { $0 === shown },
                      "rendered by the coordinator's renderer instead")

        // Another font size: rendered from the markdown at the current size.
        let small = MarkdownNSRenderer(baseFontSize: 12).render(blocks: MarkdownContent("Small words").blocks)
        let other = self.rig("Current words") { $0.cachedAttributedString = small }
        XCTAssertEqual(other.shownText, "Current words")
        XCTAssertEqual((other.textView.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize,
                       other.fontSettings.scaledMessage(16.5))
    }

    func testU8_APrebuiltStringIsGivenTheMessageAndTheChat() throws {
        let prebuilt = renderMarkdownBlocks(MarkdownContent("Before\n\n![p](senko://workspace/none.png)\n\nAfter").blocks)
        var picture: ImageAttachment?
        prebuilt.enumerateAttribute(.attachment, in: NSRange(location: 0, length: prebuilt.length)) { value, _, _ in
            if let found = value as? ImageAttachment { picture = found }
        }
        let attachment = try XCTUnwrap(picture)
        XCTAssertNil(attachment.messageId)
        XCTAssertNil(attachment.sessionId)
        let message = UUID()
        let chat = session()
        let rig = rig("x") { $0.cachedAttributedString = prebuilt; $0.messageId = message; $0.sessionId = chat }
        XCTAssertTrue(rig.attachments(ImageAttachment.self).first === attachment)
        XCTAssertEqual(attachment.messageId, message)
        XCTAssertEqual(attachment.sessionId, chat)
    }

    func testU8_TheRendererIsToldTheMessageTheChatAndTheBlockBeforeItRenders() throws {
        let message = UUID()
        let block = UUID()
        let chat = session()
        let rig = rig("Before\n\n![p](senko://workspace/none.png)\n\nAfter") {
            $0.messageId = message; $0.blockId = block; $0.sessionId = chat
        }
        let renderer = rig.coordinator.renderer
        XCTAssertEqual(renderer.messageId, message)
        XCTAssertEqual(renderer.blockId, block)
        XCTAssertEqual(renderer.sessionId, chat)
        let picture = try XCTUnwrap(rig.attachments(ImageAttachment.self).first)
        XCTAssertEqual(picture.messageId, message)
        XCTAssertEqual(picture.sessionId, chat)

        let next = UUID()
        rig.set { $0.blockId = next; $0.markdown = "Other" }
        XCTAssertEqual(renderer.blockId, next)
    }

    // MARK: U9 pictures

    func testU9_ALoadedPictureWrittenAsARelativePathIsDroppedByEveryRender() throws {
        let chat = session()
        try MediaFixtures.png(300, 150, at: MediaFixtures.sessionFolder(chat).appendingPathComponent("pic.png"))
        let markdown = "Before\n\n![p](./pic.png)\n\nAfter"
        let rig = rig(markdown) { $0.sessionId = chat }
        XCTAssertTrue(rig.settle(until: 5) { rig.attachments(ImageAttachment.self).first?.loadedImage != nil })
        rig.settle(0.8)
        let picture = try XCTUnwrap(rig.attachments(ImageAttachment.self).first)
        let view = try XCTUnwrap(rig.view(for: picture))
        XCTAssertEqual(picture.loadedFingerprint?.hasPrefix(chat + "|senko://workspace/pic.png|"), true)
        XCTAssertEqual(senkoMediaCacheKey(for: picture.source, sessionID: picture.sessionId), "./pic.png",
                       "the key of the link as written is never the key the picture was loaded under")
        XCTAssertFalse(picture.needsViewRebuild)
        rig.watchEdits()

        rig.set { $0.markdown = markdown + " more" }
        rig.settle(1)

        XCTAssertEqual(rig.edits.characterEdits, [edit(14, 5, 5)], "appended in place, so no pass ran")
        XCTAssertTrue(rig.attachments(ImageAttachment.self).first === picture)
        XCTAssertNil(picture.loadedImage, "dropped by the render")
        XCTAssertNil(picture.loadedFingerprint)
        XCTAssertTrue(picture.needsViewRebuild, "and nothing has built a new view or started a load since")
        XCTAssertTrue(rig.view(for: picture) === view, "the old view, still showing the picture, stays")
    }

    func testU9_ALoadedPictureWithAFullLinkIsKeptUntilItsKeyChanges() throws {
        let chat = session()
        let file = MediaFixtures.sessionFolder(chat).appendingPathComponent("pic.png")
        try MediaFixtures.png(300, 150, at: file)
        let markdown = "Before\n\n![p](senko://workspace/pic.png)\n\nAfter"
        let rig = rig(markdown) { $0.sessionId = chat }
        XCTAssertTrue(rig.settle(until: 5) { rig.attachments(ImageAttachment.self).first?.loadedImage != nil })
        rig.settle(0.8)
        let picture = try XCTUnwrap(rig.attachments(ImageAttachment.self).first)

        rig.set { $0.markdown = markdown + " more" }
        XCTAssertNotNil(picture.loadedImage)
        XCTAssertFalse(picture.needsViewRebuild)

        // The file is written again and its remembered fingerprint replaced: the key of the link changes with it.
        rig.settle(0.8)
        try MediaFixtures.png(200, 200, at: file)
        SenkoMediaCache.shared.setFingerprint("changed-by-the-test", for: file.path)
        rig.set { $0.markdown = markdown + " more words" }
        XCTAssertTrue(rig.attachments(ImageAttachment.self).first === picture)
        XCTAssertNil(picture.loadedFingerprint, "the render compared the keys and dropped the picture")
    }

    // MARK: U5, U2 font size and width

    func testU5_AFontSizeChangeRendersEverythingNew() throws {
        let rig = rig(codeOnly)
        rig.settle(0.8)
        let code = try XCTUnwrap(rig.attachments(CodeBlockAttachment.self).first)
        let codeView = try XCTUnwrap(rig.view(for: code))
        XCTAssertEqual(rig.coordinator.lastFontSize, 16.67, accuracy: 0.01)
        XCTAssertEqual(rig.size.height, 134.67, accuracy: 0.01)
        rig.watchEdits()

        rig.fontSettings.messageBaseScale = .extraLarge
        rig.settle(0.5)

        XCTAssertEqual(rig.edits.characterEdits, [edit(0, 12, 0)], "the same markdown, rendered and set again")
        XCTAssertEqual((rig.textView.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize ?? 0,
                       20.17, accuracy: 0.01)
        XCTAssertEqual(rig.coordinator.lastFontSize, 20.17, accuracy: 0.01)
        XCTAssertEqual(rig.coordinator.renderer.theme.baseFontSize, 20.17, accuracy: 0.01)
        let newCode = try XCTUnwrap(rig.attachments(CodeBlockAttachment.self).first)
        XCTAssertFalse(newCode === code)
        XCTAssertEqual(newCode.theme.baseFontSize, 20.17, accuracy: 0.01)
        XCTAssertFalse(try XCTUnwrap(rig.view(for: newCode)) === codeView)
        XCTAssertNil(codeView.superview)
        XCTAssertEqual(rig.size.height, 147.33, accuracy: 0.01)
        XCTAssertEqual(rig.textView.lastComputedHeight, 147.33, accuracy: 0.01)
    }

    func testU2_TheFirstUpdateAfterAWidthChangeRebuildsTablesOnceAndEmptiesTheSizeCache() throws {
        let rig = rig("Words here.\n\n| A | B |\n|---|---|\n| one | two |\n\nEnd")
        rig.settle(0.3)
        let table = try XCTUnwrap(rig.attachments(TableAttachment.self).first)
        rig.updateAgain()   // an update at the first width, so that the wrapper has seen it
        rig.set { $0.width = 500 }
        rig.settle(0.5)
        // The text view's own layout pass has dealt with the new width by now.
        let generation = table.contentGeneration
        let tableView = try XCTUnwrap(rig.view(for: table))
        XCTAssertEqual(rig.textView.textContainer.size.width, 500)
        rig.watchEdits()

        // The wrapper notices the width at its next update, whatever causes that update.
        rig.coordinator.cachedSizes[777] = 1
        rig.updateAgain()
        XCTAssertEqual(table.contentGeneration, generation + 1, "the table was told about the width once more")
        XCTAssertNil(rig.coordinator.cachedSizes[777], "the cache was emptied")
        XCTAssertEqual(rig.coordinator.cachedSizeMarkdownCount, 51, "the count is left as it was")
        XCTAssertFalse(try XCTUnwrap(rig.view(for: table)) === tableView, "and a pass ran")
        XCTAssertEqual(rig.edits.characterEdits, [], "the text is not rendered again")
        XCTAssertTrue(table.needsLayoutInvalidation, "the mark the table set is left for the next render")

        // The width is remembered: the update after that does nothing.
        let settledView = try XCTUnwrap(rig.view(for: table))
        rig.coordinator.cachedSizes[777] = 1
        rig.updateAgain()
        XCTAssertEqual(table.contentGeneration, generation + 1)
        XCTAssertEqual(rig.coordinator.cachedSizes[777], 1)
        XCTAssertTrue(rig.view(for: table) === settledView)
    }

    func testU2_AWidthNoUpdateHasSeenBeforeIsNotAChange() throws {
        // The first update of a new view runs before the view has a width, and a width of 1 or less is not
        // remembered. So the first update that sees a real width has nothing to compare it with.
        let rig = rig("Words here.\n\n| A | B |\n|---|---|\n| one | two |\n\nEnd")
        rig.settle(0.3)
        let table = try XCTUnwrap(rig.attachments(TableAttachment.self).first)
        rig.set { $0.width = 500 }
        rig.settle(0.5)
        let generation = table.contentGeneration
        rig.coordinator.cachedSizes[777] = 1
        rig.updateAgain()
        XCTAssertEqual(table.contentGeneration, generation)
        XCTAssertEqual(rig.coordinator.cachedSizes[777], 1)
    }

    func testU2_AWidthChangeTogetherWithNewTextIsJustARender() throws {
        let markdown = "Words here.\n\n| A | B |\n|---|---|\n| one | two |\n\nEnd"
        let rig = rig(markdown)
        rig.settle(0.3)
        let table = try XCTUnwrap(rig.attachments(TableAttachment.self).first)
        rig.updateAgain()
        rig.set { $0.width = 500 }
        rig.settle(0.5)
        let generation = table.contentGeneration
        rig.set { $0.markdown = markdown + " more" }
        rig.settle(0.3)
        XCTAssertEqual(table.contentGeneration, generation, "no width handling when the text changed in the same update")
        // And the width was remembered by that update all the same.
        rig.updateAgain()
        XCTAssertEqual(table.contentGeneration, generation)
    }

    // MARK: U7, U14 the fade and replaced text, debug hooks

    func testU7_ARewriteStopsTheFadeBeforeTheNewTextGoesIn() {
        let rig = rig("Hello `co")
        rig.settle(0.8)
        rig.show("Hello `code", until: "Hello `code")
        // Not an extension of the markdown: a rewrite. The fade of "de" is stopped, nothing is painted later.
        rig.show("Jello `code` x", until: "Jello \u{200A}code\u{200A} x")
        rig.settle(1.2)
        let fresh = self.rig("Jello `code` x")
        XCTAssertEqual(colours(rig.textView), colours(fresh.textView))
    }

    func testU7_AFadeLeftRunningPaintsItsOldColourOverReplacedText() {
        let rig = rig("Hello `co")
        rig.settle(0.8)
        rig.show("Hello `code", until: "Hello `code")
        // The markdown only grew, so this is no rewrite and the fade of "de" goes on; but the rendered text was
        // replaced, and "de" now belongs to a code span with its own colour.
        rig.show("Hello `code` x", until: "Hello \u{200A}code\u{200A} x")
        rig.settle(1.2)
        let fresh = self.rig("Hello `code` x")
        XCTAssertEqual(colours(fresh.textView).map { $0.split(separator: " ").first.map(String.init) ?? "" },
                       ["0+6", "6+6", "12+2"], "a fresh render: text, the code span, text")
        let shown = colours(rig.textView)
        XCTAssertEqual(shown.map { $0.split(separator: " ").first.map(String.init) ?? "" },
                       ["0+6", "6+3", "9+2", "11+1", "12+2"], "the two characters that were fading are cut out of the span")
        XCTAssertEqual(shown[2].dropFirst(4), shown[0].dropFirst(4), "and ended in the plain text colour")
        XCTAssertEqual(shown[1].dropFirst(4), colours(fresh.textView)[1].dropFirst(4))
    }

    func testU14_DebugSnapshotAfterEveryRender() {
        let rig = rig("Hello")
        SnapshotPhases.start()
        rig.set { $0.markdown = "Hello **bold**" }
        XCTAssertEqual(SnapshotPhases.recorded.filter { $0.hasPrefix("afterUpdateUIView") }, ["afterUpdateUIView shown"])
        SnapshotPhases.clear()
        rig.updateAgain()
        XCTAssertEqual(SnapshotPhases.recorded, [])
    }

    // MARK: RF1

    func testRF1_AStreamedReplyGrowsWithoutJumpingReportsItsHeightAndKeepsASelectionWhileAppending() throws {
        let reply = """
        # Plan

        First we look at the numbers and then we decide what to do about them, one step at a time.

        - one item that is long enough to wrap around at least once in a narrow column of text
        - a second item

        ```swift
        let total = values.reduce(0, +)
        print(total)
        ```

        > A quoted line that closes the reply.

        Done, with a last sentence that is long enough to need a second line on a phone.
        """
        let hosted = listRig(String(reply.prefix(20)))
        let rig = hosted.rig
        rig.settle(0.3)
        let view = rig.textView
        rig.watchEdits()
        let selection = NSRange(location: 1, length: 3)
        view.selectedRange = selection
        var lastHeight = rig.size.height
        var reports = 0
        var cut = 20
        var steps = 0
        var appendedInPlace = 0
        var replacedWhole = 0
        while cut < reply.count {
            cut = min(reply.count, cut + 23)
            let chunk = String(reply.prefix(cut))
            let before = hosted.layout.invalidations
            rig.edits.reset()
            rig.set { $0.markdown = chunk }
            steps += 1
            XCTAssertTrue(rig.textView === view, "the same text view all along")
            XCTAssertEqual(view.rawMarkdown, chunk)
            XCTAssertEqual(view.lastComputedHeight, rig.fittedHeight, accuracy: 1, "step \(steps): the committed height is the laid-out one")
            XCTAssertEqual(rig.size.height, rig.fittedHeight, accuracy: 1, "step \(steps): and so is the height SwiftUI gave")
            XCTAssertGreaterThanOrEqual(rig.size.height, lastHeight - 1, "step \(steps): the view never shrinks")
            XCTAssertLessThanOrEqual(hosted.layout.invalidations - before, 1, "step \(steps): at most one report per chunk")
            XCTAssertEqual(view.contentOffset, .zero)
            XCTAssertEqual(view.frame.origin, .zero)
            XCTAssertLessThanOrEqual(rig.edits.characterEdits.count, 1, "step \(steps): at most one change of the text per chunk")
            if let change = rig.edits.characterEdits.first, change.location == 0 {
                // The whole text was set again: UIKit puts the caret at the end, and the wrapper does not restore.
                replacedWhole += 1
                XCTAssertEqual(view.selectedRange, NSRange(location: view.textStorage.length, length: 0), "step \(steps)")
                view.selectedRange = selection
            } else {
                appendedInPlace += rig.edits.characterEdits.count
                XCTAssertEqual(view.selectedRange, selection, "step \(steps): an append in place leaves the selection alone")
            }
            reports += hosted.layout.invalidations - before
            lastHeight = rig.size.height
        }
        XCTAssertGreaterThan(appendedInPlace, 0)
        XCTAssertGreaterThan(replacedWhole, 0)
        rig.settle(0.8)
        XCTAssertEqual(steps, 16)
        XCTAssertEqual(rig.size.height, 417.67, accuracy: 0.01)
        XCTAssertEqual(view.lastComputedHeight, 417.67, accuracy: 1)
        XCTAssertEqual(view.attachmentViews.count, 1)
        XCTAssertGreaterThan(reports, 5)
    }
}
