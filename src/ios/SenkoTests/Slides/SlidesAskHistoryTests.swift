import XCTest
@testable import Senko

/// SD_HISTORY_MARK / SD_HISTORY_SQUASH through DeckWorker on a real deck (spec §5): two edits squash into one "Senko edit"
/// step; a stale squash changes nothing. Android twin: DeckNativeTest's history tests.
@MainActor
final class SlidesAskHistoryTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws { hosting = SlidesHosting() }
    override func tearDown() async throws { await hosting.tearDown() }

    private func undoLabel(_ model: DeckModel) async throws -> DeckValue {
        try await model.worker.query("document.inspect", projectID: model.snapshot?.projectID)["undo"]
    }

    private func texts(_ model: DeckModel) -> [String] {
        model.state["slide"]["shapes"].array.map { $0["text"].text }.filter { !$0.isEmpty }
    }

    func testMarkAndSquashMakeOneSenkoEditStep() async throws {
        let model = try await hosting.model()
        let id = try XCTUnwrap(model.snapshot?.projectID)
        let start = UInt64(model.state["revision"].number)
        let marked = try await model.worker.historyMark(projectID: id)
        XCTAssertEqual(marked, start, "a mark changes nothing")
        await model.insertTextBox("One")
        await model.insertTextBox("Two")
        XCTAssertNil(model.error)
        let last = UInt64(model.state["revision"].number)
        let squashed = try await model.worker.historySquash(revision: last, projectID: id)
        XCTAssertTrue(squashed)
        await model.refresh()
        XCTAssertEqual(UInt64(model.state["revision"].number), last + 1)
        let label = try await undoLabel(model)
        XCTAssertEqual(label, .string("Senko edit"))
        await model.command("edit.undo")
        XCTAssertFalse(texts(model).contains("One") || texts(model).contains("Two"), "one Undo takes both boxes back: \(texts(model))")
    }

    func testAStaleSquashChangesNothing() async throws {
        let model = try await hosting.model()
        let id = try XCTUnwrap(model.snapshot?.projectID)
        _ = try await model.worker.historyMark(projectID: id)
        await model.insertTextBox("Senko")
        let senko = UInt64(model.state["revision"].number)
        await model.insertTextBox("Mine")
        do {
            _ = try await model.worker.historySquash(revision: senko, projectID: id)
            XCTFail("a stale squash must fail")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Presentation changed"), error.localizedDescription)
        }
        await model.command("edit.undo")
        XCTAssertTrue(texts(model).contains("Senko"), "the steps stayed apart: Undo took back only the newest")
        XCTAssertFalse(texts(model).contains("Mine"))
    }
}
