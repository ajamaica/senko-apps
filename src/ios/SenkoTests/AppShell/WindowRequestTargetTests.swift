import XCTest
@testable import Senko

@MainActor
final class WindowRequestTargetTests: XCTestCase {
    private func id(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }

    private func w(_ n: Int, key: Bool = false, foreground: Bool = true, sessions: Set<String> = []) -> WindowCandidate {
        WindowCandidate(id: id(n), isKey: key, isForeground: foreground, sessionIds: sessions)
    }

    private func resolve(_ origin: String?, _ windows: [WindowCandidate]) -> UUID? {
        WindowRequestTarget.resolve(origin: origin, among: windows)
    }

    func testRequestingChatsWindowWinsOverKeyWindow() {
        XCTAssertEqual(resolve("b", [w(1, key: true), w(2, sessions: ["b"])]), id(2))
    }

    func testKeyWindowWinsWithoutOrigin() {
        XCTAssertEqual(resolve(nil, [w(1), w(2, key: true)]), id(2))
    }

    func testUnknownOriginFallsBackToKeyWindow() {
        XCTAssertEqual(resolve("gone", [w(1), w(2, key: true)]), id(2))
    }

    func testNoKeyWindowUsesOldestForegroundWindow() {
        XCTAssertEqual(resolve(nil, [w(1, foreground: false), w(2, foreground: true), w(3, foreground: true)]), id(2))
    }

    func testNothingForegroundUsesOldestWindow() {
        XCTAssertEqual(resolve(nil, [w(1, foreground: false), w(2, foreground: false)]), id(1))
    }

    func testNoWindowsResolvesToNil() {
        XCTAssertNil(resolve(nil, []))
    }

    func testExternalDisplaySceneDoesNotCount() {
        // A lone registered window is the target with no key window, whatever else is connected.
        XCTAssertEqual(resolve(nil, [w(1, foreground: false)]), id(1))
    }

    func testOriginPrefersKeyThenForegroundThenOldest() {
        XCTAssertEqual(resolve("s", [w(1, sessions: ["s"]), w(2, key: true, sessions: ["s"])]), id(2))
        XCTAssertEqual(resolve("s", [w(1, foreground: false, sessions: ["s"]), w(2, sessions: ["s"])]), id(2))
        XCTAssertEqual(resolve("s", [w(1, foreground: false, sessions: ["s"]), w(2, foreground: false, sessions: ["s"])]), id(1))
    }

    // MARK: Presentation ownership

    @MainActor private final class Fixture {
        let registry = SenkoWindowRegistry()
        let a = SenkoWindowContext()
        let b = SenkoWindowContext()
        private var key: UUID

        init() {
            key = a.id
            registry.candidate = { [unowned self] in
                WindowCandidate(id: $0.id, isKey: $0.id == key, isForeground: true, sessionIds: [])
            }
            registry.register(a)
            registry.register(b)
        }

        func setKey(_ id: UUID) { key = id }
    }

    func testPresentationStaysWithItsWindowWhenKeyChanges() {
        let f = Fixture()
        XCTAssertTrue(f.registry.owns(f.a, presentation: "clip", active: true))
        f.setKey(f.b.id)
        XCTAssertTrue(f.registry.owns(f.a, presentation: "clip", active: true))
        XCTAssertFalse(f.registry.owns(f.b, presentation: "clip", active: true))
    }

    func testPresentationMovesWhenItsWindowCloses() {
        let f = Fixture()
        XCTAssertTrue(f.registry.owns(f.a, presentation: "clip", active: true))
        f.registry.unregister(f.a)
        XCTAssertTrue(f.registry.owns(f.b, presentation: "clip", active: true))
    }

    func testInactivePresentationClearsOwner() {
        let f = Fixture()
        XCTAssertTrue(f.registry.owns(f.a, presentation: "clip", active: true))
        XCTAssertFalse(f.registry.owns(f.a, presentation: "clip", active: false))
        f.setKey(f.b.id)
        XCTAssertTrue(f.registry.owns(f.b, presentation: "clip", active: true))
    }

    // MARK: Registration

    private func registry(key: SenkoWindowContext? = nil) -> SenkoWindowRegistry {
        let registry = SenkoWindowRegistry()
        registry.candidate = { WindowCandidate(id: $0.id, isKey: $0.id == key?.id, isForeground: true, sessionIds: []) }
        return registry
    }

    func testUnregisteredWindowIsTargetWhenNoneAreRegistered() {
        let registry = registry()
        XCTAssertTrue(registry.isTarget(SenkoWindowContext(), origin: nil))
    }

    func testUnregisteredWindowIsNotTargetBesideARegisteredOne() {
        let registry = registry()
        let registered = SenkoWindowContext()
        registry.register(registered)
        XCTAssertFalse(registry.isTarget(SenkoWindowContext(), origin: nil))
        XCTAssertTrue(registry.isTarget(registered, origin: nil))
    }

    func testIsTargetFollowsRegisterAndUnregister() {
        let a = SenkoWindowContext()
        let b = SenkoWindowContext()
        let registry = registry(key: a)
        registry.register(a)
        registry.register(b)
        XCTAssertTrue(registry.isTarget(a, origin: nil))
        XCTAssertFalse(registry.isTarget(b, origin: nil))
        registry.unregister(a)
        XCTAssertTrue(registry.isTarget(b, origin: nil))
        XCTAssertFalse(registry.isTarget(a, origin: nil))
    }

    func testDoomedKeyWindowIsNeverTargetOrOwner() {
        let doomed = SenkoWindowContext()
        let kept = SenkoWindowContext()
        doomed.participates = false
        let registry = SenkoWindowRegistry()
        registry.candidate = { WindowCandidate(id: $0.id, isKey: $0.id == doomed.id, isForeground: true, sessionIds: []) }
        registry.register(doomed)
        registry.register(kept)
        doomed.registry = registry
        kept.registry = registry
        XCTAssertFalse(doomed.isTarget(origin: nil))
        XCTAssertTrue(kept.isTarget(origin: nil))
        XCTAssertFalse(registry.owns(doomed, presentation: "clip", active: true))
        XCTAssertTrue(registry.owns(kept, presentation: "clip", active: true))
        XCTAssertTrue(registry.hasKeptWindow(besides: doomed))
        XCTAssertFalse(registry.hasKeptWindow(besides: kept))
    }

    func testTargetIsTheWindowShowingTheOrigin() {
        let a = SenkoWindowContext(), b = SenkoWindowContext()
        let registry = SenkoWindowRegistry()
        registry.candidate = { WindowCandidate(id: $0.id, isKey: $0.id == a.id, isForeground: true, sessionIds: $0.sessionIds) }
        b.sessionIds = ["chatB"]
        registry.register(a)
        registry.register(b)
        XCTAssertTrue(registry.target(origin: "chatB") === b)
        XCTAssertTrue(registry.target(origin: nil) === a)
        XCTAssertTrue(registry.target(origin: "gone") === a)
    }

    func testTargetSkipsBlankWindowsAndIsNilWithNoWindows() {
        let doomed = SenkoWindowContext()
        doomed.participates = false
        let registry = SenkoWindowRegistry()
        XCTAssertNil(registry.target(origin: nil))
        registry.register(doomed)
        XCTAssertNil(registry.target(origin: nil))
    }

    func testWindowReaderUsesTheContextsOwnRegistry() {
        let context = SenkoWindowContext()
        let registry = SenkoWindowRegistry()
        context.registry = registry
        let reader = SenkoWindowReader.WindowView()
        reader.context = context
        reader.sync(UIWindow())
        XCTAssertTrue(registry.target(origin: nil) === context)
        reader.sync(nil)
        XCTAssertNil(registry.target(origin: nil))
    }
}
