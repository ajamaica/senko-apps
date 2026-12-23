import XCTest
@testable import Senko

final class LaunchWindowPolicyTests: XCTestCase {
    private func stale(sessionId: String? = "a") -> SenkoWindowRoute {
        SenkoWindowRoute(sessionId: sessionId, chatOnly: true, launchId: UUID())
    }

    func testSingleWindowDevicesAlwaysKeep() {
        var policy = LaunchWindowPolicy()
        XCTAssertEqual(policy.decide(route: stale(), supportsMultipleWindows: false), .keep)
        XCTAssertFalse(policy.mainClaimed)
    }

    func testChatOnlyRouteShowsAsMainWindowWhereOneWindowIsAllThereIs() {
        let saved = stale(sessionId: "a")
        let shown = LaunchWindowPolicy.shown(saved, supportsMultipleWindows: false)
        XCTAssertEqual(shown?.id, saved.id)
        XCTAssertNil(shown?.chatOnly)
        XCTAssertNil(shown?.sessionId)
    }

    func testRoutesShowUnchangedOtherwise() {
        let chatOnly = stale()
        XCTAssertEqual(LaunchWindowPolicy.shown(chatOnly, supportsMultipleWindows: true), chatOnly)
        let plain = SenkoWindowRoute(sessionId: "a")
        XCTAssertEqual(LaunchWindowPolicy.shown(plain, supportsMultipleWindows: false), plain)
        XCTAssertNil(LaunchWindowPolicy.shown(nil, supportsMultipleWindows: false))
    }

    func testNilRouteKeepsAndClaimsMain() {
        var policy = LaunchWindowPolicy()
        XCTAssertEqual(policy.decide(route: nil, supportsMultipleWindows: true), .keep)
        XCTAssertTrue(policy.mainClaimed)
    }

    func testCurrentLaunchRouteKeeps() {
        var policy = LaunchWindowPolicy()
        _ = policy.decide(route: nil, supportsMultipleWindows: true)
        let route = SenkoWindowRoute(sessionId: "a", chatOnly: true)
        XCTAssertEqual(policy.decide(route: route, supportsMultipleWindows: true), .keep)
    }

    func testRemountOfCurrentLaunchRouteKeeps() {
        var policy = LaunchWindowPolicy()
        let route = SenkoWindowRoute(sessionId: "a", chatOnly: true)
        XCTAssertEqual(policy.decide(route: route, supportsMultipleWindows: true), .keep)
        XCTAssertEqual(policy.decide(route: route, supportsMultipleWindows: true), .keep)
    }

    func testRemountOfAdoptedOrDismissedWindowKeepsItsDecision() {
        var policy = LaunchWindowPolicy()
        let first = stale()
        let second = stale()
        XCTAssertEqual(policy.decide(route: first, supportsMultipleWindows: true), .adopt)
        XCTAssertEqual(policy.decide(route: first, supportsMultipleWindows: true), .adopt)
        XCTAssertEqual(policy.decide(route: second, supportsMultipleWindows: true), .dismiss)
        XCTAssertEqual(policy.decide(route: second, supportsMultipleWindows: true), .dismiss)
        // Once adopted, the rewritten route is from this launch and stays.
        XCTAssertEqual(policy.decide(route: LaunchWindowPolicy.adopted(first), supportsMultipleWindows: true), .keep)
    }

    func testFirstStaleWindowBecomesMain() {
        var policy = LaunchWindowPolicy()
        XCTAssertEqual(policy.decide(route: stale(), supportsMultipleWindows: true), .adopt)
        XCTAssertTrue(policy.mainClaimed)
    }

    func testLaterStaleWindowIsDismissed() {
        var policy = LaunchWindowPolicy()
        _ = policy.decide(route: nil, supportsMultipleWindows: true)
        XCTAssertEqual(policy.decide(route: stale(), supportsMultipleWindows: true), .dismiss)
    }

    func testRouteSavedByOldVersionIsStale() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","sessionId":"a","chatOnly":true}"#
        let route = try JSONDecoder().decode(SenkoWindowRoute.self, from: Data(json.utf8))
        XCTAssertNil(route.launchId)
        var policy = LaunchWindowPolicy()
        XCTAssertEqual(policy.decide(route: route, supportsMultipleWindows: true), .adopt)
    }

    func testAdoptedRouteIsAPlainMainWindow() {
        let route = stale()
        let adopted = LaunchWindowPolicy.adopted(route)
        XCTAssertNil(adopted.chatOnly)
        XCTAssertNil(adopted.sessionId)
        XCTAssertEqual(adopted.launchId, SenkoWindowRoute.currentLaunch)
        XCTAssertEqual(adopted.id, route.id)
    }

    func testDismissOnlyWhenAnotherKeptWindowExists() {
        let policy = LaunchWindowPolicy()
        XCTAssertEqual(policy.finalize(.dismiss, keptWindowExists: true), .dismiss)
        XCTAssertEqual(policy.finalize(.dismiss, keptWindowExists: false), .adopt)
    }

    func testFinalizeLeavesKeepAndAdoptAlone() {
        let policy = LaunchWindowPolicy()
        for exists in [true, false] {
            XCTAssertEqual(policy.finalize(.keep, keptWindowExists: exists), .keep)
            XCTAssertEqual(policy.finalize(.adopt, keptWindowExists: exists), .adopt)
        }
    }

    func testStaleWindowArrivingAfterMainClosedAdoptsInsteadOfDismissing() {
        var policy = LaunchWindowPolicy()
        _ = policy.decide(route: stale(), supportsMultipleWindows: true)
        let later = policy.decide(route: stale(), supportsMultipleWindows: true)
        XCTAssertEqual(later, .dismiss)
        // The first window has since closed, so nothing is kept.
        XCTAssertEqual(policy.finalize(later, keptWindowExists: false), .adopt)
    }

    // MARK: Sessions that never connected

    private func session(_ id: String, connected: Bool, window: Bool = true) -> LaunchSession {
        LaunchSession(id: id, isAppWindow: window, isConnected: connected)
    }

    func testUnconnectedWindowsCloseAndConnectedOnesStay() {
        var policy = LaunchWindowPolicy()
        let sessions = [session("main", connected: true), session("other-space", connected: false),
                        session("beside-main", connected: true), session("far-away", connected: false)]
        XCTAssertEqual(policy.sessionsToClose(sessions, supportsMultipleWindows: true), ["other-space", "far-away"])
    }

    func testOnlyAppWindowsClose() {
        var policy = LaunchWindowPolicy()
        let sessions = [session("main", connected: true), session("external", connected: false, window: false)]
        XCTAssertEqual(policy.sessionsToClose(sessions, supportsMultipleWindows: true), [])
    }

    func testSweepRunsOnceSoALaterSessionIsNeverClosed() {
        var policy = LaunchWindowPolicy()
        let sessions = [session("main", connected: true), session("old", connected: false)]
        XCTAssertEqual(policy.sessionsToClose(sessions, supportsMultipleWindows: true), ["old"])
        // A window opened later in this run, between creation and connection.
        let later = [session("main", connected: true), session("just-made", connected: false)]
        XCTAssertEqual(policy.sessionsToClose(later, supportsMultipleWindows: true), [])
    }

    func testSweepIsOffOnSingleWindowDevices() {
        var policy = LaunchWindowPolicy()
        let sessions = [session("main", connected: true), session("old", connected: false)]
        XCTAssertEqual(policy.sessionsToClose(sessions, supportsMultipleWindows: false), [])
    }

    func testSweepNeverClosesEverything() {
        var policy = LaunchWindowPolicy()
        XCTAssertEqual(policy.sessionsToClose([session("old", connected: false)], supportsMultipleWindows: true), [])
    }

    // MARK: Which devices have windows

    func testOnlyIPadCountsAsMultipleWindows() {
        // Info.plist turns multiple scenes on, so a phone and the fold report true too.
        XCTAssertFalse(LaunchWindowPolicy.supportsMultipleWindows(idiom: .phone, scenesEnabled: true))
        XCTAssertTrue(LaunchWindowPolicy.supportsMultipleWindows(idiom: .pad, scenesEnabled: true))
        XCTAssertFalse(LaunchWindowPolicy.supportsMultipleWindows(idiom: .pad, scenesEnabled: false))
        XCTAssertTrue(LaunchWindowPolicy.supportsMultipleWindows(idiom: .mac, scenesEnabled: true))
        XCTAssertFalse(LaunchWindowPolicy.supportsMultipleWindows(idiom: .mac, scenesEnabled: false))
    }
}

/// The decision a window's context carries from the moment it exists.
@MainActor
final class LaunchWindowStateTests: XCTestCase {
    private var savedPolicy = LaunchWindowPolicy()

    override func setUp() async throws {
        savedPolicy = LaunchWindowState.policy
        LaunchWindowState.policy = LaunchWindowPolicy()
    }

    override func tearDown() async throws {
        LaunchWindowState.policy = savedPolicy
    }

    private func stale() -> SenkoWindowRoute {
        SenkoWindowRoute(sessionId: "a", chatOnly: true, launchId: UUID())
    }

    private func state(_ route: SenkoWindowRoute?, into registry: SenkoWindowRegistry) -> LaunchWindowState {
        let state = LaunchWindowState(route: route, supportsMultipleWindows: true)
        state.windowContext.registry = registry
        return state
    }

    func testKeptWindowParticipatesFromTheStart() {
        let registry = SenkoWindowRegistry()
        let kept = state(nil, into: registry)
        XCTAssertEqual(kept.decision, .keep)
        XCTAssertTrue(kept.windowContext.participates)
    }

    func testDoomedWindowNeverParticipates() {
        let registry = SenkoWindowRegistry()
        let kept = state(nil, into: registry)
        let doomed = state(stale(), into: registry)
        XCTAssertEqual(doomed.decision, .dismiss)
        XCTAssertFalse(doomed.windowContext.participates, "known before the window reader can register it")
        registry.register(doomed.windowContext)
        registry.register(kept.windowContext)
        XCTAssertTrue(registry.target(origin: nil) === kept.windowContext)
        XCTAssertFalse(doomed.windowContext.isTarget(origin: nil))
    }

    func testAdoptingWindowJoinsOnceAdoptionFinishes() {
        let registry = SenkoWindowRegistry()
        let adopting = state(stale(), into: registry)
        XCTAssertEqual(adopting.decision, .adopt)
        XCTAssertFalse(adopting.windowContext.participates)
        registry.register(adopting.windowContext)
        XCTAssertNil(registry.target(origin: nil))
        adopting.finishAdoption()
        XCTAssertEqual(adopting.decision, .keep)
        XCTAssertTrue(adopting.windowContext.participates)
        XCTAssertTrue(registry.target(origin: nil) === adopting.windowContext)
    }

    func testAnAdoptingWindowCountsAsKeptForTheWindowsItReplaces() {
        let registry = SenkoWindowRegistry()
        let main = state(stale(), into: registry)
        let doomed = state(stale(), into: registry)
        registry.register(main.windowContext)
        registry.register(doomed.windowContext)
        // The doomed window's check may run before main's adoption task.
        XCTAssertTrue(registry.hasKeptWindow(besides: doomed.windowContext))
        XCTAssertFalse(registry.hasKeptWindow(besides: main.windowContext), "a doomed window is never kept")
    }
}
