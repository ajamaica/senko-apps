import ObjectiveC
import UIKit
import XCTest
@testable import Senko

/// A parent that takes itself out of the hierarchy while UIKit asks it a question during a responder change.
final class LeavingHolder: UIView {
    var leaveWhenAsked = false
    private(set) var left = false

    override var canBecomeFirstResponder: Bool {
        if leaveWhenAsked {
            leaveWhenAsked = false
            left = true
            removeFromSuperview()
        }
        return super.canBecomeFirstResponder
    }
}

/// Additions from the behaviour review of the rewrite (`docs/cleanroom/ios/chat-markdown-textview.md`):
/// V1 and V15 (one attachment object in several places), V2 (the half-point edge), K2 (the container before
/// layout), V12 (drawing after a window change), S5 (the list found before `super`).
@MainActor
final class ChatMarkdownTextViewReviewTests: XCTestCase {
    private var windows: [UIWindow] = []

    override func tearDown() async throws {
        for window in windows { window.isHidden = true }
        windows = []
    }

    private func window() -> UIWindow {
        let window = TextViewFixtures.window()
        windows.append(window)
        return window
    }

    private func touch(_ view: SelectableMarkdownTextView) {
        view.textStorage.append(NSAttributedString(string: " ", attributes: [.font: UIFont.systemFont(ofSize: 16.5)]))
        view.layoutIfNeeded()
    }

    /// The boxes of every attachment run, in text order, in container coordinates.
    private func boxes(in view: UITextView) -> [CGRect] {
        var found: [CGRect] = []
        let storage = view.textStorage
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value is NSTextAttachment else { return }
            let glyphs = view.layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            found.append(view.layoutManager.boundingRect(forGlyphRange: glyphs, in: view.textContainer))
        }
        return found
    }

    // MARK: V15 one attachment object in several places

    /// The renderer hands out one object for the same formula, picture, video or sound source wherever it appears.
    func testV15_TheSameFormulaTwiceGetsAViewInBothPlaces() {
        let view = TextViewFixtures.hosted("A $x$ and $x$ again", in: window())
        let attachments = TextViewFixtures.attachments(in: view)
        XCTAssertEqual(attachments.count, 2)
        XCTAssertTrue(attachments[0] === attachments[1], "one object, two runs")
        XCTAssertEqual(view.attachmentViews.count, 2)
        XCTAssertFalse(view.attachmentViews[0] === view.attachmentViews[1], "a view of its own for each run")
        XCTAssertTrue(view.attachmentViews.allSatisfy { $0.superview === view })
        XCTAssertLessThan(view.attachmentViews[0].frame.minX + 30, view.attachmentViews[1].frame.minX)
        XCTAssertEqual(view.attachmentViewMap.count, 1)
        XCTAssertTrue(view.attachmentViewMap[ObjectIdentifier(attachments[0])] === view.attachmentViews[1], "the map has the last run's view")
        XCTAssertFalse(view.needsAttachmentRecovery)
    }

    func testV15_TheSamePictureTwiceGetsAViewInBothPlaces() {
        let view = TextViewFixtures.hosted("![](file:///no/such/p.png)\n\ntext\n\n![](file:///no/such/p.png)", in: window())
        let attachments = TextViewFixtures.attachments(in: view)
        XCTAssertTrue(attachments.count == 2 && attachments[0] === attachments[1])
        let places = boxes(in: view)
        XCTAssertEqual(view.attachmentViews.count, 2)
        XCTAssertFalse(view.attachmentViews[0] === view.attachmentViews[1])
        TextViewFixtures.assertPoint(view.attachmentViews[0].frame.origin, places[0].origin)
        TextViewFixtures.assertPoint(view.attachmentViews[1].frame.origin, places[1].origin)
        XCTAssertEqual(view.attachmentViews.map(\.frame.size), [CGSize(width: 360, height: 200), CGSize(width: 360, height: 200)])
    }

    /// On a later pass every run finds the map's view and keeps it; the view the first run got earlier is
    /// left where it is, still a subview, and is no longer in the list (Known bugs 17).
    func testV15_ALaterPassKeepsTheMapsViewForEveryRunAndLeavesTheOtherViewBehind() {
        let view = TextViewFixtures.hosted("![](file:///no/such/p.png)\n\ntext\n\n![](file:///no/such/p.png)", in: window())
        let first = view.attachmentViews[0]
        let last = view.attachmentViews[1]
        let firstFrame = first.frame
        touch(view)
        view.updateAttachmentViews()
        let places = boxes(in: view)
        XCTAssertEqual(view.attachmentViews.count, 2)
        XCTAssertTrue(view.attachmentViews[0] === last)
        XCTAssertTrue(view.attachmentViews[1] === last)
        TextViewFixtures.assertPoint(last.frame.origin, places[1].origin, "moved for each run in turn, it ends on the last")
        XCTAssertTrue(first.superview === view, "not removed")
        XCTAssertEqual(first.frame, firstFrame, "and not moved")
        XCTAssertFalse(view.needsAttachmentRecovery)

        // A layout pass moves only the map's view.
        first.frame.origin.y += 7
        view.setNeedsLayout()
        view.layoutIfNeeded()
        XCTAssertEqual(first.frame.origin.y, firstFrame.origin.y + 7)
        TextViewFixtures.assertPoint(last.frame.origin, places[1].origin)

        // Clearing removes what the list holds; the view left behind stays.
        view.clearAllAttachmentViews()
        XCTAssertNil(last.superview)
        XCTAssertTrue(first.superview === view)
    }

    /// Every run is checked against the view the map had before the pass, also after an earlier run replaced it.
    func testV15_EachRunIsCheckedAgainstTheViewFromBeforeThePass() throws {
        let view = TextViewFixtures.hosted("![](file:///no/such/p.png)\n\ntext\n\n![](file:///no/such/p.png)", in: window())
        let picture = try TextViewFixtures.first(ImageAttachment.self, in: view)
        let before = view.attachmentViews[1]
        picture.needsViewRebuild = true
        touch(view)
        view.updateAttachmentViews()
        let places = boxes(in: view)
        XCTAssertFalse(picture.needsViewRebuild)
        XCTAssertEqual(view.attachmentViews.count, 2)
        XCTAssertFalse(view.attachmentViews[0] === before, "the first run used the flag up and got a new view")
        XCTAssertTrue(view.attachmentViews[1] === before, "the second run found the old view again, with the flag clear, and kept it")
        XCTAssertTrue(before.superview === view, "added again after the first run removed it")
        XCTAssertTrue(view.attachmentViewMap[ObjectIdentifier(picture)] === before)
        TextViewFixtures.assertPoint(view.attachmentViews[0].frame.origin, places[0].origin)
        TextViewFixtures.assertPoint(before.frame.origin, places[1].origin)
    }

    func testV15_TheFirstRefreshClearsBothViewsAndBuildsBothAgain() {
        let view = TextViewFixtures.hosted("![](file:///no/such/p.png)\n\ntext\n\n![](file:///no/such/p.png)", in: window())
        let old = view.attachmentViews
        view.refreshAttachmentViews()
        TextViewFixtures.spin(0.2)
        XCTAssertTrue(old.allSatisfy { $0.superview == nil })
        XCTAssertEqual(view.attachmentViews.count, 2)
        XCTAssertFalse(view.attachmentViews[0] === view.attachmentViews[1])
        XCTAssertTrue(view.attachmentViews.allSatisfy { $0.superview === view })
    }

    // MARK: V2 the edge of the width test

    func testV2_AWidthExactlyHalfAPointOffMakesThePassRun() throws {
        let view = TextViewFixtures.hosted("| A | B |\n|---|---|\n| 1 | 2 |\n\n---", in: window())
        let table = try TextViewFixtures.first(TableAttachment.self, in: view)
        touch(view)
        view.updateAttachmentViews()
        table.onOpenURL = nil
        view.frame.size.width = 360.5
        view.layoutIfNeeded()
        XCTAssertEqual(view.textContainer.size.width, 360.5)
        XCTAssertNil(table.onOpenURL, "half a point is no width change for the layout pass (L4)")
        view.updateAttachmentViews()
        XCTAssertNotNil(table.onOpenURL, "but the pass needs the width closer than half a point to be skipped")
    }

    func testV10_AWidthExactlyHalfAPointOffMakesTheRefreshRebuild() {
        let view = TextViewFixtures.hosted("text\n\n---", in: window())
        view.refreshAttachmentViews()
        TextViewFixtures.spin(0.2)
        let rule = view.attachmentViews[0]
        view.refreshAttachmentViews()
        TextViewFixtures.spin(0.2)
        XCTAssertTrue(view.attachmentViews[0] === rule, "the same width: in place")
        view.frame.size.width = 360.5
        view.layoutIfNeeded()
        TextViewFixtures.spin(0.2)
        XCTAssertTrue(view.attachmentViews[0] === rule, "no width change for the layout pass, so no refresh")
        view.refreshAttachmentViews()
        TextViewFixtures.spin(0.2)
        XCTAssertFalse(view.attachmentViews[0] === rule, "half a point off: rebuilt")
    }

    // MARK: K2 the container before the first layout

    func testK2_TheContainerHasNoSizeBeforeTheViewHasOne() {
        let view = SelectableMarkdownTextView()
        XCTAssertEqual(view.textContainer.size, .zero)
        XCTAssertTrue(view.textContainer.heightTracksTextView)
        view.attributedText = TextViewFixtures.render("text\n\n---")
        view.updateAttachmentViews()
        XCTAssertEqual(view.textContainer.size, .zero, "a pass puts the height back")
        XCTAssertEqual(view.attachmentViews.map(\.frame.width), [10_000_000], "no line width: the box is not narrowed")
        view.frame = CGRect(x: 0, y: 0, width: 360, height: 100)
        XCTAssertEqual(view.textContainer.size, CGSize(width: 360, height: 92))
    }

    // MARK: V12 drawing after a window change

    func testV12_TheViewsOwnDrawingComesBackOnlyWithARedrawRequest() {
        let host = window()
        let view = TextViewFixtures.hosted("> quoted line\n\nAfter.", in: host)
        view.frame.size.height = 200
        TextViewFixtures.spin(0.3)
        XCTAssertNotNil(view.layer.contents)
        view.removeFromSuperview()
        XCTAssertNil(view.layer.contents)
        host.addSubview(view)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        TextViewFixtures.spin(0.3)
        XCTAssertNil(view.layer.contents, "nothing in the view asks for a redraw on the way back")
        view.updateAttachmentViews()
        TextViewFixtures.spin(0.3)
        XCTAssertNotNil(view.layer.contents, "a pass that runs does")
    }

    // MARK: S5 the list is found once

    func testS5_TheListFoundBeforeSuperIsTheOneUnlockedAndCleared() {
        let host = window()
        host.makeKeyAndVisible()
        let list = NoAnimationCollectionView(frame: host.bounds, collectionViewLayout: UICollectionViewFlowLayout())
        host.addSubview(list)
        let holder = LeavingHolder(frame: CGRect(x: 0, y: 0, width: 360, height: 300))
        list.addSubview(holder)
        let view = SelectableMarkdownTextView()
        view.frame = holder.bounds
        holder.addSubview(view)
        view.attributedText = TextViewFixtures.render("Some text to select here.")
        XCTAssertTrue(view.becomeFirstResponder())
        view.selectedRange = NSRange(location: 0, length: 4)
        view.updateSelectionState()
        XCTAssertTrue(list.hasActiveTextSelection)
        XCTAssertTrue(list.trackedTextResponder === view)

        holder.leaveWhenAsked = true
        _ = view.resignFirstResponder()
        XCTAssertTrue(holder.left, "UIKit asked the parent during the change, and the parent left the list")
        XCTAssertFalse(list.offsetLocked, "the list that was locked is unlocked")
        XCTAssertNil(list.trackedTextResponder)
        XCTAssertFalse(list.hasActiveTextSelection)
    }
}
