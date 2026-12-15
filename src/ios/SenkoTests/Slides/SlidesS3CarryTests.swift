import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// S2 carry-overs fixed in S3: the Aa sheet's "up" flag follows the queue's onDismiss/fallback rather than onDisappear,
/// and an ended review never publishes. Android twins: SlidesControlsTest.
@MainActor
final class SlidesS3CarryTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    /// `onGone` runs on the sheet's onDismiss and on the fallback when SwiftUI sends none; Docs' and Sheets' queues don't set it.
    func testTheFormatQueueSaysWhenTheSheetHasGone() async throws {
        let queue = OfficeFormatQueue(grace: 0.1)
        var gone = 0
        queue.onGone = { gone += 1 }
        queue.sheetAppeared()
        queue.sheetDismissed()
        XCTAssertEqual(gone, 1, "onDismiss")
        queue.sheetAppeared()
        queue.sheetUnwanted { false }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(gone, 2, "the fallback for an onDismiss SwiftUI didn't send")
        var ranAfterGone = false
        queue.onGone = { gone += 1 }
        queue.sheetAppeared()
        queue.run(formatOpen: true, asPanel: false, leave: {}, sheetWanted: { false }) { ranAfterGone = gone == 3 }
        queue.sheetDismissed()
        XCTAssertTrue(ranAfterGone, "what waited runs after onGone, so the text editor sees the sheet gone")
    }

    /// N1 (iOS side): a review closed while it waits for a busy model never starts. (That a later command doesn't revive an
    /// ended review is M6's `testAReviewWaitsForABusyModelAndEnds`; not repeated here, pre-flight D9.)
    func testAReviewClosedWhileItWaitsNeverStarts() async throws {
        let model = try await hosting.model()
        model.busy = true
        let review = Task { await model.review("review.spelling") }
        try await Task.sleep(for: .milliseconds(200))
        model.endReview()
        model.busy = false
        await review.value
        XCTAssertEqual(model.reviewKind, "", "the closed review never ran")
        XCTAssertEqual(model.reviewResult, .null)
    }

    /// N1, the in-flight half: a review closed while its query runs publishes nothing, neither its result nor its error.
    /// `review` sets `busy` and suspends on the query with no suspension in between, so once `busy` is seen the query is
    /// in flight, and `endReview()` runs before the query's continuation can resume on the main actor.
    func testAReviewClosedWhileItsQueryRunsPublishesNothing() async throws {
        let model = try await hosting.model()
        let failing = Task { await model.review("review.no-such-query") }
        await failing.value
        XCTAssertNotNil(model.error, "control: the unknown query fails when its review stays open")
        model.error = nil
        model.endReview()
        for id in ["review.spelling", "review.no-such-query"] {
            let review = Task { await model.review(id) }
            while !model.busy { await Task.yield() }
            model.endReview()
            await review.value
            XCTAssertEqual(model.reviewKind, "", "\(id): the closed review published no kind")
            XCTAssertEqual(model.reviewResult, .null, "\(id): …no result")
            XCTAssertNil(model.error, "\(id): …and no error")
        }
    }

    // MARK: The Aa sheet's backstop (Task 6 fix round 1)

    /// The Aa sheet's backstop: a reclaim tells DeckScreen when nothing at all is presented over the editor (so a
    /// `formatSheetUp` left set by an onDismiss SwiftUI dropped clears), and never while a sheet is still up or leaving
    /// (the early-onDisappear bug).
    func testAReclaimSaysWhenNothingIsPresentedOverTheEditor() async throws {
        let model = try await hosting.model()
        let window = hosting.host(Color.clear, width: 600)
        let controller = try XCTUnwrap(window.rootViewController)
        let host = SlidesKeyCommandHost.HostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        host.model = model
        var nothingPresented = 0
        host.nothingPresented = { nothingPresented += 1 }
        controller.view.addSubview(host)
        defer { host.removeFromSuperview() }
        let looked = await waitUntil { nothingPresented > 0 }
        XCTAssertTrue(looked, "the reclaim when the host appears finds nothing presented")
        controller.present(UIViewController(), animated: false)
        try await Task.sleep(for: .milliseconds(300))
        nothingPresented = 0
        host.reclaim(tries: 3)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(nothingPresented, 0, "never while a sheet is up")
        controller.dismiss(animated: false)
        host.reclaim()
        let gone = await waitUntil { nothingPresented > 0 }
        XCTAssertTrue(gone, "…and once it has gone, the reclaim says so")
    }

    /// S2 carry (drawPreset): shapes come from Insert, which sends the tile's preset (the same params SlidesToolView's
    /// gallery builds). A pin for the chips' removal: it passes before and after Task 10.
    func testInsertsShapesDrawTheChosenPreset() async throws {
        let model = try await hosting.model()
        let catalog = try XCTUnwrap(model.snapshot?.catalog)
        let tile = try XCTUnwrap(SlideGallery.tiles(.shapes, catalog: catalog).first { $0.key == "ellipse" }, "the shapes gallery has an ellipse")
        var params = tile.params
        params["rect"] = DeckPlacement.parameter(width: 200, height: 120, state: model.state)
        await model.command(SlideGallery.shapes.command, params)
        XCTAssertNil(model.error)
        let id = try XCTUnwrap(model.selected.first)
        XCTAssertEqual(model.state["slide"]["shapes"].array.first { $0["id"] == id }?["preset"].text, "ellipse")
    }

    /// Every S3 word is translated in the long and the CJK languages (spec §6): no English falls through.
    func testTheS3WordsAreTranslated() throws {
        let saved = Bundle.main.languageBundle
        defer { Bundle.main.languageBundle = saved }
        /// The S3 words, in whichever language bundle is current.
        func words() -> [String: String] {
            ["nudge": SlideKeys.title(.nudgeLeft), "far": SlideKeys.title(.nudgeDownFar), "select": SlidesCanvasWords.tool(.select),
             "scribble": SlidesCanvasWords.tool(.scribble), "fit": SlidesCanvasWords.zoom(.fit), "multiple": AppLocalized("Select Multiple"),
             "path": AppLocalized("Finish Path"), "tools": AppLocalized("Canvas Tools"), "draw": AppLocalized("Draw")]
        }
        let english = words()
        for language in ["de", "ru", "ja"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            Bundle.main.languageBundle = try XCTUnwrap(Bundle(path: path))
            // None of these words is spelled as in English in de, ru or ja (checked against the catalog), so equal means untranslated.
            for (key, word) in words() {
                XCTAssertNotEqual(word, english[key], "\(language): \(key) is still English")
                XCTAssertFalse(word.isEmpty, "\(language): \(key)")
            }
            XCTAssertTrue(SlideKeys.title(.nudgeDownFar).contains("10"), "\(language): the ×10 survives")
        }
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }
}
