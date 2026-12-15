import UIKit
import XCTest
@testable import Senko

/// Chat spec part C (§C.3, test gaps C.12 22–24): the lifecycle singletons —
/// session activity tracker (with its thread-safe mirror), keep-screen-awake
/// controller, and the view-model cache's cap, eviction and stale flags.
@MainActor
final class ChatLifecycleCharacterizationTests: XCTestCase {

    private func yieldMain(_ seconds: TimeInterval = 0.05) {
        let e = expectation(description: "yield")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { e.fulfill() }
        wait(for: [e], timeout: seconds + 5)
    }

    // MARK: - SessionActivityTracker

    func testDraftAliasFollowsTheRealSessionInBothQueries() {
        let tracker = SessionActivityTracker.shared
        let real = "char-real-\(UUID().uuidString)", draft = "__new__\(UUID().uuidString)"
        defer { tracker.setInactive(real, source: "test") }

        tracker.setActive(real, source: "test")
        tracker.setDraftAlias(draft: draft, real: real)
        XCTAssertTrue(tracker.isActive(draft))
        XCTAssertTrue(SessionActivityTracker.isActiveThreadSafe(draft))
        let offMain = DispatchQueue.global().sync { SessionActivityTracker.isActiveThreadSafe(draft) }
        XCTAssertTrue(offMain)
        XCTAssertFalse(tracker.activeSessions.contains(draft), "the active set holds real ids only")

        tracker.setInactive(real, source: "test")
        XCTAssertNil(tracker.draftAliases[draft], "the alias is removed with its real session")
        XCTAssertFalse(tracker.isActive(draft))
        XCTAssertFalse(SessionActivityTracker.isActiveThreadSafe(draft))
        XCTAssertFalse(SessionActivityTracker.isActiveThreadSafe(real))
    }

    func testToolInfoStampsOnlyOnNameChangeAndLatestToolNamePicksTheNewest() {
        let tracker = SessionActivityTracker.shared
        let a = "char-a-\(UUID().uuidString)", b = "char-b-\(UUID().uuidString)"
        defer {
            tracker.setInactive(a, source: "test")
            tracker.setInactive(b, source: "test")
        }
        tracker.setActive(a, source: "test")
        tracker.setActive(b, source: "test")

        tracker.updateToolInfo(sessionId: a, toolName: "shell_execute", toolStatus: "running")
        let stamped = tracker.sessionToolInfo[a]?.lastToolChange
        XCTAssertNotNil(stamped)
        XCTAssertNotEqual(stamped, .distantPast)
        tracker.updateToolInfo(sessionId: a, toolName: "shell_execute", toolStatus: "done")
        XCTAssertEqual(tracker.sessionToolInfo[a]?.lastToolChange, stamped, "status-only change keeps the stamp")
        XCTAssertEqual(tracker.sessionToolInfo[a]?.toolStatus, "done")

        tracker.updateToolInfo(sessionId: b, toolName: "file_read", toolStatus: "running")
        XCTAssertEqual(tracker.latestToolName(), "file_read")

        tracker.updateLoopIteration(a, iteration: 7)
        XCTAssertEqual(tracker.sessionToolInfo[a]?.loopIteration, 7)
        tracker.updateSessionTitle(a, title: "T")
        XCTAssertEqual(tracker.sessionToolInfo[a]?.title, "T")

        tracker.setInactive(b, source: "test")
        XCTAssertNil(tracker.sessionToolInfo[b], "tool info goes with the session")
        XCTAssertEqual(tracker.latestToolName(), "shell_execute")
    }

    func testLatestToolNameIgnoresInactiveAndEmptyNames() {
        let tracker = SessionActivityTracker.shared
        let idle = "char-idle-\(UUID().uuidString)"
        tracker.updateToolInfo(sessionId: idle, toolName: "zzz_unique_tool", toolStatus: "x")
        XCTAssertNotEqual(tracker.latestToolName(), "zzz_unique_tool")
        tracker.setInactive(idle, source: "test")
    }

    // MARK: - KeepScreenAwakeController (started by the app at launch)

    func testKeepAwakeFollowsTheSettingActiveSessionsAndBackground() {
        let key = KeepScreenAwakeController.userDefaultsKey
        XCTAssertEqual(key, "keepScreenAwakeDuringTasks")
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: key)
        let tracker = SessionActivityTracker.shared
        let id = "char-awake-\(UUID().uuidString)"
        defer {
            tracker.setInactive(id, source: "test")
            if let saved { defaults.set(saved, forKey: key) } else { defaults.removeObject(forKey: key) }
            yieldMain()
        }
        // Start from no running sessions of ours and the setting on.
        defaults.set(true, forKey: key)
        tracker.setActive(id, source: "test")
        yieldMain()
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled, "setting on + one active session")

        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled, "background releases synchronously")

        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        yieldMain()
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled, "foreground re-acquires after a yield")

        defaults.set(false, forKey: key)
        yieldMain()
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled, "setting off releases")
    }

    func testBackgroundInvalidatesDeferredForegroundCallback() {
        let defaults = UserDefaults.standard
        let key = KeepScreenAwakeController.userDefaultsKey
        let saved = defaults.object(forKey: key)
        let session = "foreground-race-\(UUID().uuidString)"
        defer {
            SessionActivityTracker.shared.setInactive(session, source: "test")
            if let saved { defaults.set(saved, forKey: key) } else { defaults.removeObject(forKey: key) }
            NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
            yieldMain()
        }
        defaults.set(true, forKey: key)
        SessionActivityTracker.shared.setActive(session, source: "test")
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        yieldMain()
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled, "background releases synchronously")
        yieldMain()
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled, "an obsolete foreground callback cannot reacquire")
    }

    // MARK: - ViewModelCache

    private func clearCache() {
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    func testCapEvictsTheLeastRecentlyUsedAndCancelsThem() {
        clearCache()
        let ids = (0..<8).map { "char-vmc-\($0)-\(UUID().uuidString)" }
        defer { ids.forEach { ViewModelCache.shared.remove(sessionId: $0) } }

        var vms: [AIChatViewModel] = []
        for id in ids {
            let (vm, isNew) = ViewModelCache.shared.getOrCreate(for: id)
            XCTAssertTrue(isNew)
            XCTAssertEqual(vm.sessionId, id)
            vms.append(vm)
        }
        let cached = ids.filter { ViewModelCache.shared.get(for: $0) != nil }
        XCTAssertEqual(cached, Array(ids.suffix(6)))
        // Evicting cancels the chat; an idle chat's Stop leaves no cancellation behind since the fix of known
        // bug 10 of chat-view-model-holes.md, so no evicted chat carries the flag.
        XCTAssertFalse(vms[0].userDidCancel)
        XCTAssertFalse(vms[1].userDidCancel)
        XCTAssertFalse(vms[2].userDidCancel)

        let (again, isNew) = ViewModelCache.shared.getOrCreate(for: ids[7])
        XCTAssertFalse(isNew)
        XCTAssertTrue(again === vms[7])
    }

    func testProcessingForegroundAndTrackedSessionsSurviveTheCapAndMemoryWarnings() {
        clearCache()
        let ids = (0..<9).map { "char-keep-\($0)-\(UUID().uuidString)" }
        let savedActive = AIChatViewModel.activeSessionId
        defer {
            AIChatViewModel.activeSessionId = savedActive
            SessionActivityTracker.shared.setInactive(ids[2], source: "test")
            ids.forEach { ViewModelCache.shared.remove(sessionId: $0) }
        }
        let first = ViewModelCache.shared.getOrCreate(for: ids[0]).vm
        first.isProcessing = true
        defer { first.isProcessing = false }
        _ = ViewModelCache.shared.getOrCreate(for: ids[1])
        AIChatViewModel.activeSessionId = ids[1]
        _ = ViewModelCache.shared.getOrCreate(for: ids[2])
        SessionActivityTracker.shared.setActive(ids[2], source: "test")
        for id in ids[3...] { _ = ViewModelCache.shared.getOrCreate(for: id) }

        for id in ids[0...2] { XCTAssertNotNil(ViewModelCache.shared.get(for: id), "protected \(id)") }
        XCTAssertEqual(ids.filter { ViewModelCache.shared.get(for: $0) != nil }.count, 6)
        XCTAssertNil(ViewModelCache.shared.get(for: ids[3]), "the oldest evictable one went first")

        clearCache()
        XCTAssertEqual(ids.filter { ViewModelCache.shared.get(for: $0) != nil }, Array(ids[0...2]),
                       "a memory warning evicts every evictable view model")
        XCTAssertEqual(ViewModelCache.shared.runningSessionIDs.filter { ids.contains($0) }, [ids[0]])
    }

    func testStaleFlagsOnlyApplyToCachedSessions() {
        let uncached = "char-stale-none-\(UUID().uuidString)"
        ViewModelCache.shared.markStale(sessionId: uncached)
        XCTAssertFalse(ViewModelCache.shared.consumeStaleFlag(sessionId: uncached))

        let cached = "char-stale-\(UUID().uuidString)"
        defer { ViewModelCache.shared.remove(sessionId: cached) }
        _ = ViewModelCache.shared.getOrCreate(for: cached)
        ViewModelCache.shared.markStale(sessionId: cached)
        XCTAssertTrue(ViewModelCache.shared.consumeStaleFlag(sessionId: cached))
        XCTAssertFalse(ViewModelCache.shared.consumeStaleFlag(sessionId: cached), "consumed in one step")
    }

    func testRemoveCancelsAndDraftsAreUncachedUntilCached() {
        let id = "char-draft-\(UUID().uuidString)"
        defer { ViewModelCache.shared.remove(sessionId: id) }
        let draft = ViewModelCache.shared.createDraft()
        XCTAssertNil(draft.sessionId)
        XCTAssertNil(ViewModelCache.shared.get(for: id))
        ViewModelCache.shared.cacheDraft(draft, sessionId: id)
        XCTAssertTrue(ViewModelCache.shared.get(for: id) === draft)
        ViewModelCache.shared.remove(sessionId: id)
        XCTAssertNil(ViewModelCache.shared.get(for: id))
        // Removing cancels it; idle, it keeps no cancellation flag (known bug 10, fixed after the rewrite).
        XCTAssertFalse(draft.userDidCancel)
    }

    /// The staging time is set at init (not injectable), so only the fresh
    /// side and the 30 s constant are observable here.
    func testPendingTransferStartsFreshWithAThirtySecondLimit() {
        let fresh = ViewModelCache.PendingTransfer(targetId: "t", inputText: "x", attachments: [])
        XCTAssertFalse(fresh.isStale)
        XCTAssertEqual(ViewModelCache.PendingTransfer.staleAfter, 30)
    }

    // MARK: - SessionConcurrencyManager

    func testSlotsAreFIFOAndCapAtFive() async throws {
        let mgr = SessionConcurrencyManager.shared
        XCTAssertEqual(mgr.maxConcurrent, 5)
        let ids = (0..<6).map { "char-slot-\($0)-\(UUID().uuidString)" }
        var tickets: [String: UUID] = [:]
        for id in ids.prefix(5) { tickets[id] = try await mgr.acquireSlot(sessionId: id) }
        var sixthGranted = false
        let waiter = Task { @MainActor in
            let t = try await mgr.acquireSlot(sessionId: ids[5])
            sixthGranted = true
            return t
        }
        await Task.yield(); await Task.yield()
        XCTAssertFalse(sixthGranted, "the sixth waits")

        mgr.releaseSlot(sessionId: ids[0], ticket: UUID())
        await Task.yield()
        XCTAssertFalse(sixthGranted, "a foreign ticket releases nothing")

        mgr.releaseSlot(sessionId: ids[0], ticket: tickets[ids[0]])
        let sixth = try await waiter.value
        XCTAssertTrue(sixthGranted)
        XCTAssertTrue(mgr.runningSessions.contains(ids[5]))
        mgr.releaseSlot(sessionId: ids[5], ticket: sixth)
        for id in ids[1..<5] { mgr.releaseSlot(sessionId: id, ticket: tickets[id]) }
        XCTAssertTrue(mgr.runningSessions.isDisjoint(with: ids))
    }

    func testCancellingAWaiterThrowsCancellation() async throws {
        let mgr = SessionConcurrencyManager.shared
        let ids = (0..<5).map { "char-cw-\($0)-\(UUID().uuidString)" }
        var tickets: [String: UUID] = [:]
        for id in ids { tickets[id] = try await mgr.acquireSlot(sessionId: id) }
        defer { for id in ids { mgr.releaseSlot(sessionId: id, ticket: tickets[id]) } }

        let extra = "char-cw-x-\(UUID().uuidString)"
        let waiter = Task { @MainActor in try await mgr.acquireSlot(sessionId: extra) }
        await Task.yield(); await Task.yield()
        mgr.cancelWait(sessionId: extra)
        do {
            _ = try await waiter.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertFalse(mgr.runningSessions.contains(extra))
    }
}
