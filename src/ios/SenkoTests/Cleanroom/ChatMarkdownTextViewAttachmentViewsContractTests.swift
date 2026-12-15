import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Rules V of `docs/cleanroom/ios/chat-markdown-textview.md`: hosting attachment views.
@MainActor
final class ChatMarkdownTextViewAttachmentViewsContractTests: XCTestCase {
    private var windows: [UIWindow] = []
    private var folder: URL!

    private let mixed = """
    Intro paragraph.

    ```swift
    let x = 1
    ```

    | A | B |
    |---|---|
    | 1 | 2 |

    ---

    Outro paragraph.
    """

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

    /// Changes the storage length without touching any attachment, so the next pass cannot be skipped.
    private func touch(_ view: SelectableMarkdownTextView) {
        view.textStorage.append(NSAttributedString(string: " ", attributes: [.font: UIFont.systemFont(ofSize: 16.5)]))
        view.layoutIfNeeded()
    }

    private func showsPicture(_ view: UIView) -> Bool {
        view.subviews.contains { $0 is UIImageView || $0.subviews.contains { $0 is UIImageView } }
    }

    // MARK: V1 result of a pass

    func testV1_OneViewPerAttachmentInTextOrder() {
        let view = TextViewFixtures.hosted(mixed, in: window())
        let attachments = TextViewFixtures.attachments(in: view)
        XCTAssertEqual(attachments.map { String(describing: type(of: $0)) },
                       ["CodeBlockAttachment", "TableAttachment", "ThematicBreakAttachment"])
        XCTAssertEqual(view.attachmentViews.count, 3)
        XCTAssertEqual(view.attachmentViewMap.count, 3)
        for (index, attachment) in attachments.enumerated() {
            XCTAssertTrue(view.attachmentViewMap[ObjectIdentifier(attachment)] === view.attachmentViews[index])
            XCTAssertTrue(view.attachmentViews[index].superview === view)
        }
        let hosted = view.subviews.filter { sub in view.attachmentViews.contains { $0 === sub } }
        XCTAssertEqual(hosted.map(ObjectIdentifier.init), view.attachmentViews.map(ObjectIdentifier.init),
                       "subview order is text order")
        XCTAssertLessThan(view.attachmentViews[0].frame.minY, view.attachmentViews[1].frame.minY)
        XCTAssertLessThan(view.attachmentViews[1].frame.minY, view.attachmentViews[2].frame.minY)
    }

    func testV1_ViewsOfAttachmentsThatLeftAreRemoved() {
        let view = TextViewFixtures.hosted(mixed, in: window())
        let old = view.attachmentViews
        TextViewFixtures.show("Only text now.", in: view)
        XCTAssertTrue(view.attachmentViews.isEmpty)
        XCTAssertTrue(view.attachmentViewMap.isEmpty)
        XCTAssertTrue(old.allSatisfy { $0.superview == nil })
    }

    func testV1_KeptViewsKeepTheirPlaceAndNewOnesGoOnTop() throws {
        let view = TextViewFixtures.hosted("---\n\ntext", in: window())
        let rule = try XCTUnwrap(view.attachmentViews.first)
        // The same attributed string plus a second rule line: the first attachment object is the same.
        let longer = NSMutableAttributedString(attributedString: view.attributedText)
        longer.append(TextViewFixtures.render("\n\n---"))
        view.attributedText = longer
        view.layoutIfNeeded()
        view.updateAttachmentViews()
        XCTAssertEqual(view.attachmentViews.count, 2)
        XCTAssertTrue(view.attachmentViews[0] === rule, "the same object keeps its view")
        let hosted = view.subviews.filter { sub in view.attachmentViews.contains { $0 === sub } }
        XCTAssertTrue(hosted.first === rule)
    }

    // MARK: V2 skipped pass

    func testV2_APassWithNothingToDoDoesNothing() throws {
        let view = TextViewFixtures.hosted(mixed, in: window())
        let table = try TextViewFixtures.first(TableAttachment.self, in: view)
        let views = view.attachmentViews
        XCTAssertNotNil(table.onOpenURL)
        table.onOpenURL = nil
        views[0].frame.origin = CGPoint(x: 3, y: 5)
        view.updateAttachmentViews()
        XCTAssertNil(table.onOpenURL, "skipped: nothing is set again")
        XCTAssertEqual(views[0].frame.origin, CGPoint(x: 3, y: 5), "skipped: nothing is moved")
        XCTAssertEqual(view.attachmentViews.map(ObjectIdentifier.init), views.map(ObjectIdentifier.init))
    }

    func testV2_AFlagOnAKeptPictureWaitsWhileThePassIsSkipped() throws {
        let file = try MediaFixtures.png(120, 60, at: folder.appendingPathComponent("p.png"))
        let view = TextViewFixtures.hosted("![](\(file.absoluteString))\n\ntext", in: window())
        let picture = try TextViewFixtures.first(ImageAttachment.self, in: view)
        XCTAssertTrue(TextViewFixtures.spin(until: 5) { picture.loadedImage != nil })
        TextViewFixtures.spin(0.2)
        let shown = try TextViewFixtures.view(of: ImageAttachment.self, in: view)
        XCTAssertTrue(showsPicture(shown))
        picture.needsViewRebuild = true
        view.updateAttachmentViews()
        XCTAssertTrue(picture.needsViewRebuild, "skipped")
        XCTAssertTrue(try TextViewFixtures.view(of: ImageAttachment.self, in: view) === shown)
        touch(view)
        view.updateAttachmentViews()
        XCTAssertFalse(picture.needsViewRebuild, "acted on once the pass runs")
        XCTAssertFalse(try TextViewFixtures.view(of: ImageAttachment.self, in: view) === shown)
        XCTAssertNil(shown.superview)
    }

    func testV2_ClearingAndTableChangesDefeatTheSkip() throws {
        let view = TextViewFixtures.hosted(mixed, in: window())
        let table = try TextViewFixtures.first(TableAttachment.self, in: view)
        let tableView = try TextViewFixtures.view(of: TableAttachment.self, in: view)
        table.invalidateCachedLayoutForWidthChange()
        XCTAssertTrue(table.needsViewRebuild)
        view.updateAttachmentViews()
        XCTAssertFalse(table.needsViewRebuild, "a raised table generation makes the pass run")
        XCTAssertFalse(try TextViewFixtures.view(of: TableAttachment.self, in: view) === tableView)

        table.onOpenURL = nil
        view.clearAllAttachmentViews()
        view.updateAttachmentViews()
        XCTAssertNotNil(table.onOpenURL, "after clearing the pass runs")
        XCTAssertEqual(view.attachmentViews.count, 3)
    }

    // MARK: V3 placement

    func testV3_ABlockViewSitsAtItsBoxInContainerCoordinates() throws {
        let view = TextViewFixtures.hosted(mixed, in: window())
        let codeBox = try TextViewFixtures.box(of: CodeBlockAttachment.self, in: view)
        let tableBox = try TextViewFixtures.box(of: TableAttachment.self, in: view)
        let ruleBox = try TextViewFixtures.box(of: ThematicBreakAttachment.self, in: view)
        TextViewFixtures.assertPoint(view.attachmentViews[0].frame.origin, codeBox.origin, "no inset is added")
        TextViewFixtures.assertPoint(view.attachmentViews[1].frame.origin, tableBox.origin)
        TextViewFixtures.assertPoint(view.attachmentViews[2].frame.origin, ruleBox.origin)
        // Literal positions for this message at 360 wide, default text size (Known bugs 4: 4 above the reserved boxes).
        TextViewFixtures.assertRect(view.attachmentViews[0].frame, 0, 36.056, 360, 66.667, "code block")
        TextViewFixtures.assertRect(view.attachmentViews[1].frame, 0, 112.735, 359, 72, "table")
        TextViewFixtures.assertRect(view.attachmentViews[2].frame, 0, 202.747, 360, 1, "rule")
        XCTAssertEqual(TextViewFixtures.glyphs(of: "Intro", in: view).minY, 0, accuracy: 0.01, "the text itself is drawn 4 lower")
    }

    func testV3_APassNeverResizesAKeptView() throws {
        let view = TextViewFixtures.hosted("text\n\n---\n\nmore", in: window())
        let rule = try XCTUnwrap(view.attachmentViews.first)
        let origin = rule.frame.origin
        rule.frame = CGRect(x: 40, y: 50, width: 11, height: 13)
        touch(view)
        view.updateAttachmentViews()
        XCTAssertTrue(view.attachmentViews.first === rule)
        TextViewFixtures.assertPoint(rule.frame.origin, origin)
        XCTAssertEqual(rule.frame.size, CGSize(width: 11, height: 13))
    }

    func testV3_AnInlineFormulaSitsOnItsGlyphWithTheInset() throws {
        let view = TextViewFixtures.hosted("The value $x^2$ is here.", in: window())
        let formula = try TextViewFixtures.first(MathAttachment.self, in: view)
        XCTAssertFalse(formula.isBlock)
        formula.onLoad = nil
        formula.performRender()
        XCTAssertNotNil(formula.renderedImage)
        touch(view)
        view.updateAttachmentViews()
        let shown = try TextViewFixtures.view(of: MathAttachment.self, in: view)
        let manager = view.layoutManager
        var range = NSRange(location: NSNotFound, length: 0)
        view.textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: view.textStorage.length)) { value, found, _ in
            if value is MathAttachment { range = found }
        }
        let glyph = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil).location
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let location = manager.location(forGlyphAt: glyph)
        let bounds = formula.attachmentBounds(for: view.textContainer, proposedLineFragment: line,
                                              glyphPosition: location, characterIndex: range.location)
        XCTAssertGreaterThan(bounds.height, 0)
        XCTAssertEqual(shown.frame.minX, line.minX + location.x + bounds.origin.x, accuracy: 0.01)
        XCTAssertEqual(shown.frame.minY, line.minY + location.y - bounds.height + 4, accuracy: 0.01)
        let box = try TextViewFixtures.box(of: MathAttachment.self, in: view)
        XCTAssertNotEqual(shown.frame.minY, box.minY, "not the line's top")
    }

    // MARK: V4 new views

    func testV4_APlainAttachmentGetsNoView() {
        let view = SelectableMarkdownTextView()
        view.frame = CGRect(x: 0, y: 0, width: 360, height: 400)
        window().addSubview(view)
        let text = NSMutableAttributedString(attributedString: TextViewFixtures.render("---\n\ntext "))
        let plain = NSTextAttachment()
        text.append(NSAttributedString(attachment: plain))
        view.attributedText = text
        view.layoutIfNeeded()
        view.updateAttachmentViews()
        XCTAssertEqual(view.attachmentViews.count, 1)
        XCTAssertNil(view.attachmentViewMap[ObjectIdentifier(plain)])
    }

    func testV4_ViewsAreBuiltAtTheBoxWidth() throws {
        let view = TextViewFixtures.hosted(mixed, in: window(), width: 300)
        XCTAssertEqual(view.attachmentViews[0].frame.width, 300, accuracy: 0.01)
        XCTAssertEqual(view.attachmentViews[2].frame.width, 300, accuracy: 0.01)
    }

    // MARK: V5 code blocks by position

    func testV5_AChangedCodeBlockKeepsItsViewAndTakesItsNewHeight() throws {
        let view = TextViewFixtures.hosted("text\n\n```\none\n```", in: window())
        let first = try TextViewFixtures.first(CodeBlockAttachment.self, in: view)
        let shown = try TextViewFixtures.view(of: CodeBlockAttachment.self, in: view)
        let height = shown.frame.height
        TextViewFixtures.show("text\n\n```\none\ntwo\nthree\n```", in: view)
        let second = try TextViewFixtures.first(CodeBlockAttachment.self, in: view)
        XCTAssertFalse(first === second)
        XCTAssertTrue(try TextViewFixtures.view(of: CodeBlockAttachment.self, in: view) === shown)
        XCTAssertNil(view.attachmentViewMap[ObjectIdentifier(first)])
        XCTAssertGreaterThan(shown.frame.height, height + 20, "the height the attachment gave the view")
        TextViewFixtures.assertPoint(shown.frame.origin, try TextViewFixtures.box(of: CodeBlockAttachment.self, in: view).origin)
        XCTAssertEqual(shown.frame.width, 360, accuracy: 0.01)
        XCTAssertTrue(shown.superview === view)
    }

    func testV5_AViewIsRememberedForItsIndexWhileTheBlockIsGone() throws {
        let view = TextViewFixtures.hosted("text\n\n```\none\n```", in: window())
        let shown = try TextViewFixtures.view(of: CodeBlockAttachment.self, in: view)
        TextViewFixtures.show("text only", in: view)
        XCTAssertNil(shown.superview)
        XCTAssertTrue(view.attachmentViews.isEmpty)
        TextViewFixtures.show("other text\n\n```\ndifferent\n```", in: view)
        XCTAssertTrue(try TextViewFixtures.view(of: CodeBlockAttachment.self, in: view) === shown, "the remembered view comes back")
        XCTAssertTrue(shown.superview === view)
    }

    func testV5_ClearingForgetsRememberedCodeViews() throws {
        let view = TextViewFixtures.hosted("text\n\n```\none\n```", in: window())
        let shown = try TextViewFixtures.view(of: CodeBlockAttachment.self, in: view)
        view.clearAllAttachmentViews()
        TextViewFixtures.show("text\n\n```\none\ntwo\n```", in: view)
        XCTAssertFalse(try TextViewFixtures.view(of: CodeBlockAttachment.self, in: view) === shown)
    }

    // MARK: V6 links in tables

    func testV6_TableLinksGoThroughTheCoordinatorReadAtTheTap() throws {
        let view = TextViewFixtures.hosted(mixed, in: window(), pass: false)
        let table = try TextViewFixtures.first(TableAttachment.self, in: view)
        XCTAssertNil(table.onOpenURL)
        view.layoutIfNeeded()
        view.updateAttachmentViews()
        let open = try XCTUnwrap(table.onOpenURL)

        // The delegate is set after the pass: the closure reads it when called.
        let coordinator = SelectableMarkdownView.Coordinator()
        var opened: [URL] = []
        coordinator.openURL = OpenURLAction { url in
            opened.append(url)
            return .handled
        }
        view.delegate = coordinator
        open(URL(string: "senko://settings")!)
        XCTAssertEqual(opened, [URL(string: "senko://settings")!])
        withExtendedLifetime(coordinator) {}
    }

    // MARK: V7 a table already shown

    /// The box of a rendered table is 2 higher than its view, so the size never fits (Known bugs 15).
    func testV7_ARenderedTableIsReplacedOnEveryPassThatRuns() throws {
        let view = TextViewFixtures.hosted(mixed, in: window())
        let table = try TextViewFixtures.first(TableAttachment.self, in: view)
        XCTAssertTrue(table.needsViewRebuild, "set by the first layout pass (L4) and not used up by a new view")
        touch(view)
        view.updateAttachmentViews()
        let shown = try TextViewFixtures.view(of: TableAttachment.self, in: view)
        let box = try TextViewFixtures.box(of: TableAttachment.self, in: view)
        XCTAssertEqual(shown.frame.height, 72, accuracy: 0.01)
        XCTAssertEqual(box.height, 74, accuracy: 0.01)
        XCTAssertFalse(table.needsViewRebuild)
        table.onOpenURL = nil
        touch(view)
        view.updateAttachmentViews()
        let replaced = try TextViewFixtures.view(of: TableAttachment.self, in: view)
        XCTAssertFalse(replaced === shown, "more than one point off: replaced, although the flag is clear")
        XCTAssertNil(shown.superview)
        XCTAssertTrue(replaced.superview === view)
        XCTAssertNotNil(table.onOpenURL, "set again for the new view")
        XCTAssertEqual(replaced.frame.height, 72, accuracy: 0.01)
    }

    func testV7_ATableWhoseSizeFitsIsKept() throws {
        let view = TextViewFixtures.hosted(mixed, in: window())
        touch(view)
        view.updateAttachmentViews()
        let shown = try TextViewFixtures.view(of: TableAttachment.self, in: view)
        let box = try TextViewFixtures.box(of: TableAttachment.self, in: view)
        // Within one point of the box in both directions: kept.
        TextViewFixtures.assertRect(box, 0, 112.735, 359, 74)
        shown.frame.size = CGSize(width: 360, height: 73)
        touch(view)
        view.updateAttachmentViews()
        XCTAssertTrue(try TextViewFixtures.view(of: TableAttachment.self, in: view) === shown)
        shown.frame.size = CGSize(width: 358, height: 75)
        touch(view)
        view.updateAttachmentViews()
        XCTAssertTrue(try TextViewFixtures.view(of: TableAttachment.self, in: view) === shown)
        shown.frame.size = CGSize(width: 357.5, height: 74)
        touch(view)
        view.updateAttachmentViews()
        XCTAssertFalse(try TextViewFixtures.view(of: TableAttachment.self, in: view) === shown, "the width counts too")
    }

    func testV7_ARebuildFlagReplacesTheViewAndKeepsTheSidewaysPosition() throws {
        let wide = "| A | B | C | D | E | F | G | H | I | J | K | L |\n|---|---|---|---|---|---|---|---|---|---|---|---|\n"
            + "| value one | value two | value three | value four | value five | value six | value seven | value eight | value nine | value ten | value eleven | value twelve |"
        let view = TextViewFixtures.hosted(wide, in: window())
        let table = try TextViewFixtures.first(TableAttachment.self, in: view)
        let shown = try TextViewFixtures.view(of: TableAttachment.self, in: view)
        let scroll = try XCTUnwrap(TableAttachment.tableScrollView(in: shown))
        XCTAssertGreaterThan(scroll.contentSize.width, scroll.bounds.width)
        table.preservedScrollOffset = nil
        scroll.setContentOffset(CGPoint(x: 37, y: 0), animated: false)
        table.preservedScrollOffset = nil
        table.needsViewRebuild = true
        touch(view)
        view.updateAttachmentViews()
        XCTAssertFalse(table.needsViewRebuild)
        XCTAssertFalse(try TextViewFixtures.view(of: TableAttachment.self, in: view) === shown)
        XCTAssertEqual(table.preservedScrollOffset, CGPoint(x: 37, y: 0))
    }

    // MARK: V8 pictures, videos, formulas already shown

    func testV8_APictureNotYetLoadedIsAskedToLoadAndGetsACallback() throws {
        let view = TextViewFixtures.hosted("![](file:///no/such/picture.png)\n\ntext", in: window())
        let picture = try TextViewFixtures.first(ImageAttachment.self, in: view)
        XCTAssertNil(picture.loadedImage)
        XCTAssertNotNil(picture.onLoad)
        let placeholder = try TextViewFixtures.view(of: ImageAttachment.self, in: view)
        picture.onLoad = nil
        touch(view)
        view.updateAttachmentViews()
        XCTAssertNotNil(picture.onLoad, "set again on every pass while not loaded")
        XCTAssertTrue(try TextViewFixtures.view(of: ImageAttachment.self, in: view) === placeholder)
    }

    func testV8_ALoadedPictureLosesItsCallbackAndKeepsItsView() throws {
        let file = try MediaFixtures.png(120, 60, at: folder.appendingPathComponent("p.png"))
        let view = TextViewFixtures.hosted("![](\(file.absoluteString))\n\ntext", in: window())
        let picture = try TextViewFixtures.first(ImageAttachment.self, in: view)
        XCTAssertTrue(TextViewFixtures.spin(until: 5) { picture.loadedImage != nil })
        TextViewFixtures.spin(0.2)
        let shown = try TextViewFixtures.view(of: ImageAttachment.self, in: view)
        XCTAssertTrue(showsPicture(shown))
        var called = 0
        picture.onLoad = { called += 1 }
        touch(view)
        view.updateAttachmentViews()
        XCTAssertNil(picture.onLoad)
        XCTAssertEqual(called, 0)
        XCTAssertTrue(try TextViewFixtures.view(of: ImageAttachment.self, in: view) === shown)
    }

    /// "Shows a picture" looks one and two levels down, and never at the view itself (Known bugs 1 and 3).
    func testV8_WhatCountsAsShowingAPicture() throws {
        let file = try MediaFixtures.png(120, 60, at: folder.appendingPathComponent("p.png"))
        let view = TextViewFixtures.hosted("![](\(file.absoluteString))\n\ntext", in: window())
        let picture = try TextViewFixtures.first(ImageAttachment.self, in: view)
        XCTAssertTrue(TextViewFixtures.spin(until: 5) { picture.loadedImage != nil })
        TextViewFixtures.spin(0.2)

        func stand(in fake: UIView) -> UIView {
            let old = view.attachmentViewMap[ObjectIdentifier(picture)]
            old?.removeFromSuperview()
            fake.frame = CGRect(x: 0, y: 0, width: 50, height: 50)
            view.addSubview(fake)
            view.attachmentViewMap[ObjectIdentifier(picture)] = fake
            view.attachmentViews = [fake]
            touch(view)
            view.updateAttachmentViews()
            return view.attachmentViewMap[ObjectIdentifier(picture)]!
        }

        let twoDown = UIView()
        let middle = UIView()
        middle.addSubview(UIImageView())
        twoDown.addSubview(middle)
        XCTAssertTrue(stand(in: twoDown) === twoDown, "an image view two levels down counts: kept (Known bugs 1)")

        let oneDown = UIView()
        oneDown.addSubview(UIImageView())
        XCTAssertTrue(stand(in: oneDown) === oneDown)

        let threeDown = UIView()
        let a = UIView(), b = UIView()
        b.addSubview(UIImageView())
        a.addSubview(b)
        threeDown.addSubview(a)
        let afterThree = stand(in: threeDown)
        XCTAssertFalse(afterThree === threeDown, "three levels down does not count: replaced")
        XCTAssertNil(threeDown.superview)

        let bare = UIImageView()
        XCTAssertFalse(stand(in: bare) === bare, "the view itself being an image view does not count")
    }

    func testV8_AVideoGetsItsCallbackOnEveryPass() throws {
        let view = TextViewFixtures.hosted("![](file:///no/such/movie.mp4)\n\ntext", in: window(), pass: false)
        let video = try TextViewFixtures.first(VideoAttachment.self, in: view)
        XCTAssertNil(video.onLoad)
        view.clearAllAttachmentViews()
        view.layoutIfNeeded()
        XCTAssertNotNil(video.onLoad, "set before the first view is built")
        video.onLoad = nil
        let shown = try TextViewFixtures.view(of: VideoAttachment.self, in: view)
        touch(view)
        view.updateAttachmentViews()
        XCTAssertNotNil(video.onLoad)
        XCTAssertTrue(try TextViewFixtures.view(of: VideoAttachment.self, in: view) === shown, "no thumbnail: kept")
    }

    func testV8_ARenderedInlineFormulaIsReplacedOnEveryPassAndABlockOneIsKept() throws {
        let view = TextViewFixtures.hosted("Inline $x^2$ here.\n\n$$y = 1$$\n\nend", in: window())
        let formulas = TextViewFixtures.attachments(in: view).compactMap { $0 as? MathAttachment }
        let inline = try XCTUnwrap(formulas.first { !$0.isBlock })
        let block = try XCTUnwrap(formulas.first { $0.isBlock })
        for formula in formulas {
            formula.onLoad = nil
            formula.performRender()
        }
        touch(view)
        view.updateAttachmentViews()
        XCTAssertNotNil(inline.onLoad)
        XCTAssertNotNil(block.onLoad)
        let inlineView = try XCTUnwrap(view.attachmentViewMap[ObjectIdentifier(inline)])
        let blockView = try XCTUnwrap(view.attachmentViewMap[ObjectIdentifier(block)])
        XCTAssertTrue(inlineView is UIImageView)
        XCTAssertTrue(showsPicture(blockView))
        touch(view)
        view.updateAttachmentViews()
        XCTAssertFalse(view.attachmentViewMap[ObjectIdentifier(inline)] === inlineView, "Known bugs 3")
        XCTAssertNil(inlineView.superview)
        XCTAssertTrue(view.attachmentViewMap[ObjectIdentifier(block)] === blockView)

        block.needsViewRebuild = true
        touch(view)
        view.updateAttachmentViews()
        XCTAssertFalse(block.needsViewRebuild)
        XCTAssertFalse(view.attachmentViewMap[ObjectIdentifier(block)] === blockView)
    }

    func testV8_OtherKindsAreAlwaysKept() throws {
        let view = TextViewFixtures.hosted("text\n\n---\n\n```\ncode\n```", in: window())
        let views = view.attachmentViews
        touch(view)
        view.updateAttachmentViews()
        XCTAssertEqual(view.attachmentViews.map(ObjectIdentifier.init), views.map(ObjectIdentifier.init))
    }

    // MARK: V10–V12 refresh

    func testV10_TheFirstRefreshRebuildsAndLaterOnesWorkInPlace() throws {
        let view = TextViewFixtures.hosted(mixed, in: window())
        let before = view.attachmentViews
        view.lastComputedHeight = 5
        view.refreshAttachmentViews()
        XCTAssertEqual(view.attachmentViews.map(ObjectIdentifier.init), before.map(ObjectIdentifier.init),
                       "nothing happens in the calling turn")
        XCTAssertEqual(view.lastComputedHeight, 5)
        TextViewFixtures.spin(0.2)
        let rebuilt = view.attachmentViews
        XCTAssertEqual(rebuilt.count, 3)
        for (old, new) in zip(before, rebuilt) {
            XCTAssertFalse(old === new, "the first refresh gives every attachment a new view")
            XCTAssertNil(old.superview)
            XCTAssertTrue(new.superview === view)
        }
        XCTAssertEqual(view.lastComputedHeight, TextViewFixtures.fits(view, width: 360), accuracy: 1,
                       "the refresh ends with a height check")

        view.refreshAttachmentViews()
        view.refreshAttachmentViews()
        TextViewFixtures.spin(0.2)
        XCTAssertTrue(view.attachmentViews[0] === rebuilt[0], "in place: the code block's view stays")
        XCTAssertTrue(view.attachmentViews[2] === rebuilt[2], "in place: the rule's view stays")
        XCTAssertFalse(view.attachmentViews[1] === rebuilt[1], "the table goes by V7")
        let rebuiltAgain = view.attachmentViews

        // Other content, or cleared views: rebuild again.
        touch(view)
        view.refreshAttachmentViews()
        TextViewFixtures.spin(0.2)
        XCTAssertFalse(view.attachmentViews[0] === rebuiltAgain[0])
        let third = view.attachmentViews
        view.clearAllAttachmentViews()
        view.updateAttachmentViews()
        let fourth = view.attachmentViews
        XCTAssertFalse(fourth[0] === third[0])
        view.refreshAttachmentViews()
        TextViewFixtures.spin(0.2)
        XCTAssertFalse(view.attachmentViews[0] === fourth[0], "the first refresh after clearing rebuilds")
    }

    func testV10_ARebuildForgetsRememberedCodeViews() throws {
        let view = TextViewFixtures.hosted("text\n\n```\none\n```", in: window())
        let shown = try TextViewFixtures.view(of: CodeBlockAttachment.self, in: view)
        view.refreshAttachmentViews()
        TextViewFixtures.spin(0.2)
        let rebuilt = try TextViewFixtures.view(of: CodeBlockAttachment.self, in: view)
        XCTAssertFalse(rebuilt === shown)
        TextViewFixtures.show("text\n\n```\none\ntwo\n```", in: view)
        XCTAssertTrue(try TextViewFixtures.view(of: CodeBlockAttachment.self, in: view) === rebuilt)
    }

    func testV10_ALoadCallbackLeadsToARefresh() throws {
        let view = TextViewFixtures.hosted("![](file:///no/such/picture.png)\n\n---", in: window())
        let picture = try TextViewFixtures.first(ImageAttachment.self, in: view)
        let before = view.attachmentViews
        let callback = try XCTUnwrap(picture.onLoad)
        callback()
        XCTAssertTrue(view.attachmentViews[1] === before[1], "not in the calling turn")
        TextViewFixtures.spin(0.2)
        XCTAssertFalse(view.attachmentViews[1] === before[1], "the first refresh rebuilt the views")
    }

    func testV11_ARefreshDropsTheRowsMemoAndTheCoordinatorsSizes() {
        let layout = MessageListLayout()
        let rig = TextViewListRig(mixed, layout: layout)
        defer { rig.close() }
        rig.cell.contentKey = "row"
        let coordinator = SelectableMarkdownView.Coordinator()
        rig.text.delegate = coordinator
        XCTAssertEqual(SelfSizingCell.renderQualifiedKey("row", for: rig.cell), "row:r0")
        for key in ["row", "row:r0", "other"] {
            layout.recordMeasuredHeight(forKey: key, height: 123, boundsWidth: rig.list.bounds.width)
            XCTAssertEqual(layout.measuredHeight(forKey: key, width: rig.list.bounds.width), 123)
        }
        coordinator.cachedSizes = [1: 2, 3: 4]
        coordinator.cachedSizeMarkdownCount = 77

        rig.text.refreshAttachmentViews()
        TextViewFixtures.spin(0.2)
        XCTAssertNil(layout.measuredHeight(forKey: "row", width: rig.list.bounds.width))
        XCTAssertNil(layout.measuredHeight(forKey: "row:r0", width: rig.list.bounds.width))
        XCTAssertEqual(layout.measuredHeight(forKey: "other", width: rig.list.bounds.width), 123)
        // Emptied, then filled by the height check that ends the refresh (H8).
        XCTAssertEqual(coordinator.cachedSizes.count, 1)
        XCTAssertNotNil(coordinator.cachedSizes[360])
        XCTAssertNil(coordinator.cachedSizes[1])
        XCTAssertEqual(coordinator.cachedSizeMarkdownCount, rig.text.textStorage.length)
        withExtendedLifetime(coordinator) {}
    }

    func testV12_ARefreshOutsideAWindowWaitsUntilTheViewIsBack() {
        let host = window()
        let view = TextViewFixtures.hosted(mixed, in: host)
        let before = view.attachmentViews
        view.removeFromSuperview()
        view.refreshAttachmentViews()
        TextViewFixtures.spin(0.2)
        XCTAssertEqual(view.attachmentViews.map(ObjectIdentifier.init), before.map(ObjectIdentifier.init), "postponed")
        XCTAssertTrue(before.allSatisfy { $0.superview === view })
        host.addSubview(view)
        XCTAssertTrue(view.attachmentViews[0] === before[0], "not in the turn it comes back")
        TextViewFixtures.spin(0.3)
        XCTAssertFalse(view.attachmentViews[0] === before[0], "replayed")
        // Nothing is owed any more.
        let after = view.attachmentViews
        view.removeFromSuperview()
        host.addSubview(view)
        TextViewFixtures.spin(0.3)
        XCTAssertEqual(view.attachmentViews.map(ObjectIdentifier.init), after.map(ObjectIdentifier.init))
    }

    // MARK: V13 clearing

    func testV13_ClearingRemovesEveryViewAndLeavesTheAttachmentsAlone() throws {
        let view = TextViewFixtures.hosted(mixed + "\n\n![](file:///no/such/picture.png)", in: window())
        let table = try TextViewFixtures.first(TableAttachment.self, in: view)
        let picture = try TextViewFixtures.first(ImageAttachment.self, in: view)
        let views = view.attachmentViews
        XCTAssertEqual(views.count, 4)
        view.clearAllAttachmentViews()
        XCTAssertTrue(view.attachmentViews.isEmpty)
        XCTAssertTrue(view.attachmentViewMap.isEmpty)
        XCTAssertTrue(views.allSatisfy { $0.superview == nil })
        XCTAssertNotNil(table.onOpenURL)
        XCTAssertNotNil(picture.onLoad)
        XCTAssertEqual(TextViewFixtures.attachments(in: view).count, 4)
    }
}
