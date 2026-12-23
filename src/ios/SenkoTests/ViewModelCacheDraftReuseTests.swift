import XCTest
@testable import Senko

/// A chat opened as a draft keeps its draft id for the life of the view
/// (`.id(draftId)`), also after its first send gives it a stored chat. When
/// SwiftUI rebuilds that view (a layout change while the app is in the
/// background, seen on the iPhone Duo), the rebuilt view must find the view
/// model that is running the turn, not start an empty draft beside it.
@MainActor
final class ViewModelCacheDraftReuseTests: XCTestCase {
    private let cache = ViewModelCache.shared

    func testDraftViewModelIsFoundByItsDraftIdOnceStored() {
        let draft = DraftSessionID.make(), real = "draft-reuse-\(UUID().uuidString)"
        defer { cache.remove(sessionId: real) }
        let vm = cache.createDraft()
        vm.draftId = draft
        XCTAssertNil(cache.get(forDraft: draft), "nothing stored yet")

        cache.cacheDraft(vm, sessionId: real)
        XCTAssertTrue(cache.get(forDraft: draft) === vm)
        XCTAssertTrue(cache.get(for: real) === vm)
    }

    func testRemovingTheStoredChatForgetsItsDraft() {
        let draft = DraftSessionID.make(), real = "draft-reuse-\(UUID().uuidString)"
        let vm = cache.createDraft()
        vm.draftId = draft
        cache.cacheDraft(vm, sessionId: real)
        cache.remove(sessionId: real)
        XCTAssertNil(cache.get(forDraft: draft))
    }

    func testRebuiltDraftViewReusesTheRunningViewModel() {
        let draft = DraftSessionID.make(), real = "draft-reuse-\(UUID().uuidString)"
        defer { cache.remove(sessionId: real) }
        let first = CachedViewModel(sessionId: nil, draftId: draft)
        XCTAssertTrue(first.isNew)
        first.vm.draftId = draft
        first.vm.sessionId = real
        cache.cacheDraft(first.vm, sessionId: real)

        let rebuilt = CachedViewModel(sessionId: nil, draftId: draft)
        XCTAssertFalse(rebuilt.isNew)
        XCTAssertTrue(rebuilt.vm === first.vm, "the rebuilt view shows the chat that is running")
        XCTAssertEqual(rebuilt.vm.sessionId, real)
    }

    /// A view that opens the stored chat by its real id resets `vm.draftId`
    /// to nil on appear; the draft view must still find the running model.
    func testDraftStaysFindableAfterTheChatIsOpenedByItsRealId() {
        let draft = DraftSessionID.make(), real = "draft-reuse-\(UUID().uuidString)"
        defer { cache.remove(sessionId: real) }
        let vm = cache.createDraft()
        vm.draftId = draft
        cache.cacheDraft(vm, sessionId: real)
        vm.draftId = nil
        XCTAssertTrue(cache.get(forDraft: draft) === vm)
    }

    func testFreshDraftStillStartsEmpty() {
        let other = CachedViewModel(sessionId: nil, draftId: DraftSessionID.make())
        XCTAssertTrue(other.isNew)
        XCTAssertNil(other.vm.sessionId)
    }

    /// Unfolding the Duo rebuilds a new chat's screen: what was typed must still be there.
    func testRebuiltDraftViewKeepsWhatWasTyped() {
        let draft = DraftSessionID.make()
        var first: CachedViewModel? = CachedViewModel(sessionId: nil, draftId: draft)
        first?.vm.inputText = "half a question"
        cache.keepDraftThroughRebuild(draft)
        first = nil
        let rebuilt = CachedViewModel(sessionId: nil, draftId: draft)
        XCTAssertFalse(rebuilt.isNew)
        XCTAssertEqual(rebuilt.vm.inputText, "half a question")
    }

    func testLeavingANewChatDropsIt() {
        let draft = DraftSessionID.make()
        autoreleasepool { CachedViewModel(sessionId: nil, draftId: draft).vm.inputText = "gone" }
        let deadline = Date().addingTimeInterval(2)
        while cache.get(forDraft: draft) != nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertNil(cache.get(forDraft: draft))
    }
}
