import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Senko

/// The S2 final review's fixes: Relink's media id (I2), "Not saved" on every mutating path (M1), the rail's private drag
/// type (M3), labelled galleries (M5) and a review that waits for a busy model (M6); the ⌘Z host's focus rules (I5) moved
/// to SlidesKeyCommandsTests (S3). Android twins: SlidesPlaybackTest, SlidesControlsTest.
@MainActor
final class SlidesFinalReviewTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    private func wait(_ window: UIWindow, _ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<100 where !condition() {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    // MARK: I2

    /// A slide with a video shape (id 3) showing media item 7, which is linked; item 8 is embedded.
    private func withMedia(_ state: DeckValue) -> DeckValue {
        guard case .object(var root) = state, case .object(var slide) = root["slide"] ?? .null,
              case .object(var document) = root["document"] ?? .null else { return state }
        slide["shapes"] = .array([.object(["id": .number(3), "kind": .string("video"), "name": .string("Video 3"),
                                           "media": .object(["id": .number(7), "video": .bool(true)])])])
        document["media"] = .array([
            .object(["id": .number(7), "name": .string("clip.mp4"), "type": .string("video/mp4"), "linked": .bool(true)]),
            .object(["id": .number(8), "name": .string("embedded.mp4"), "type": .string("video/mp4"), "linked": .bool(false)]),
        ])
        root["slide"] = .object(slide)
        root["document"] = .object(document)
        return .object(root)
    }

    func testRelinkListsOnlyLinkedMediaByItsMediaId() async throws {
        let model = try await hosting.model()
        let state = withMedia(model.state)
        XCTAssertEqual(SlidesPlayback.relinkable(state), [SlidesPlayback.Relink(media: .number(7), name: "clip.mp4")])
        XCTAssertTrue(SlidesPlayback.available(state))
        XCTAssertTrue(SlidesPlayback.relinkable(model.state).isEmpty, "a new deck has nothing linked")
        XCTAssertFalse(SlidesPlayback.available(model.state))
    }

    /// The Playback panel shows one Relink row, and it hands the router the media item's id (7), not the shape's (3).
    func testThePlaybackPanelRelinksTheMediaItem() async throws {
        let model = try await hosting.model()
        let snapshot = try XCTUnwrap(model.snapshot)
        model.snapshot = DeckSnapshot(projectID: snapshot.projectID, title: snapshot.title, state: withMedia(snapshot.state), png: snapshot.png,
                                      commands: snapshot.commands, catalog: snapshot.catalog)
        var asked: [(String, DeckValue?)] = []
        var handOffs = 0
        var router = SlidesRouter()
        router.importer = { id, media in asked.append((id, media)) }
        let window = hosting.host(SlidesPlaybackPanel(model: model, id: "slides.ribbon.playback", ribbon: true, openForm: { _ in }) { action in
            handOffs += 1
            action()
        }.environment(\.slidesRouter, router), width: 400)
        XCTAssertNotNil(hosting.element("slides.ribbon.playback.relink0", in: window))
        XCTAssertNil(hosting.element("slides.ribbon.playback.relink1", in: window), "one Relink row")
        XCTAssertTrue(try XCTUnwrap(hosting.element("slides.ribbon.playback.relink0", in: window)).accessibilityActivate())
        let answered = try await wait(window) { !asked.isEmpty }
        XCTAssertTrue(answered)
        XCTAssertEqual(handOffs, 1, "the row hands off through Playback's queue")
        XCTAssertEqual(asked.first?.0, "media.relink")
        XCTAssertEqual(asked.first?.1, .number(7))
    }

    // MARK: M1

    /// "Not saved" follows every mutating path (here `batch`, as gestures and text saves use `perform(mutating:)`), and a
    /// stale form's revision guard doesn't set it.
    func testNotSavedFollowsEveryMutatingPath() async throws {
        let model = try await hosting.model()
        await model.batch([.object(["id": .string("no.such.command"), "params": .object([:])])])
        XCTAssertNotNil(model.error)
        XCTAssertTrue(model.saveFailed, "a failed batch is Not saved")
        await model.batch([.object(["id": .string("slide.new"), "params": .object([:])])])
        XCTAssertNil(model.error)
        XCTAssertFalse(model.saveFailed, "a successful batch clears it")
        await model.command("slide.new", expected: -1)
        XCTAssertNotNil(model.error, "the stale form is refused")
        XCTAssertFalse(model.saveFailed, "…without marking the deck Not saved")
        model.error = nil
        await model.command("no.such.command")
        XCTAssertTrue(model.saveFailed)
        await model.command("slide.new")
        XCTAssertFalse(model.saveFailed)
    }

    // MARK: M3

    func testRailTilesDragAPrivateType() throws {
        let project = UUID()
        let drag = SlidesRailDrag(project: project, index: 1)
        XCTAssertEqual(drag.source(onto: 4, project: project), 1)
        XCTAssertNil(drag.source(onto: 1, project: project), "a tile dropped on itself")
        XCTAssertNil(drag.source(onto: 4, project: UUID()), "a tile from another deck")
        XCTAssertFalse(UTType.slidesRailSlide.conforms(to: .text), "dropped text is never a slide")
        let declared = (Bundle.main.object(forInfoDictionaryKey: "UTExportedTypeDeclarations") as? [[String: Any]] ?? [])
            .compactMap { $0["UTTypeIdentifier"] as? String }
        XCTAssertTrue(declared.contains(UTType.slidesRailSlide.identifier), "the type is declared in Info.plist")
        let data = try JSONEncoder().encode(drag)
        XCTAssertEqual(try JSONDecoder().decode(SlidesRailDrag.self, from: data), drag)
    }

    // MARK: M5

    func testAGalleryIsALabelledGrid() throws {
        let catalog = try JSONDecoder().decode(DeckValue.self, from: Data(SlideGalleryTests.catalogJSON.utf8))
        let window = hosting.host(SlidesGalleryGrid(tiles: SlideGallery.tiles(.shapes, catalog: catalog), owner: "slides.ribbon.shape",
                                                    wide: true, name: "Shapes") { _ in }, width: 800)
        XCTAssertEqual(hosting.element("slides.ribbon.shape.gallery", in: window)?.accessibilityLabel, "Shapes")
    }

    // MARK: M6

    /// A review asked for while the model is busy runs once it is free (it used to be dropped, leaving the sheet
    /// empty); ending it stops later snapshots re-running its query.
    func testAReviewWaitsForABusyModelAndEnds() async throws {
        let model = try await hosting.model()
        model.busy = true
        let review = Task { await model.review("review.spelling") }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.reviewKind, "", "nothing runs while busy")
        model.busy = false
        await review.value
        XCTAssertEqual(model.reviewKind, "review.spelling")
        model.endReview()
        XCTAssertEqual(model.reviewKind, "")
        await model.command("slide.new")
        XCTAssertEqual(model.reviewKind, "", "a later command doesn't bring it back")
    }
}
