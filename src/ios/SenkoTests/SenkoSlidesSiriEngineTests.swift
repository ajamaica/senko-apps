import AppIntents
import XCTest
@testable import Senko

/// Against the real Slides engine: the Siri slide intents act on the slide they name, by its id, not on the
/// slide the deck happens to have selected.
final class SenkoSlidesSiriEngineTests: XCTestCase {
    func testTitleAndDeleteHitTheNamedSlideNotTheCurrentOne() async throws {
        let locked = await MainActor.run { SessionLockStore.shared.refreshedAppLock() }
        try XCTSkipIf(locked, "App Lock is on in this host")
        let snapshot = try await DeckWorker.shared.create(title: "siri-test-\(UUID().uuidString.prefix(8))")
        let listed = try await DeckWorker.shared.list()
        let project = try XCTUnwrap(listed.first { $0.id == snapshot.projectID })
        addTeardownBlock { try? await DeckWorker.shared.delete(project) }
        let deck = SenkoPresentationEntity(project)

        for _ in 0..<3 {
            var add = SenkoCreateSlideIntent()
            add.presentation = deck
            add.slideLayout = "titleOnly"
            _ = try await add.perform()
        }
        let slides = try await SlidesSiri.slides(of: deck)
        XCTAssertGreaterThanOrEqual(slides.count, 3)
        // The last slide made is the selected one; work on the one before it.
        let middle = slides[slides.count - 2], last = slides[slides.count - 1]

        var retitle = SenkoSetSlideTitleIntent()
        retitle.target = middle
        retitle.title = "Named by Siri"
        _ = try await retitle.perform()
        let titled = try await SlidesSiri.slides(of: deck)
        XCTAssertEqual(titled.first { $0.id == middle.id }?.title, "Named by Siri")
        XCTAssertNotEqual(titled.first { $0.id == last.id }?.title, "Named by Siri")

        // Select the last slide, then delete the middle one by id, as the delete intent does after its prompt.
        try await SlidesSiri.edit(deck, [try SlidesSiri.go(last)])
        let middleID = DeckValue.number(Double(try middle.slideID()))
        let left = try await SlidesSiri.edit(deck, [SlidesSiri.command("slide.delete", ["ids": .array([middleID])])])
        XCTAssertEqual(left.count, slides.count - 1)
        XCTAssertFalse(left.contains { $0.id == middle.id })
        XCTAssertTrue(left.contains { $0.id == last.id })
    }
}
