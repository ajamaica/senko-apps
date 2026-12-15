import XCTest
@testable import Senko

@MainActor
final class WindowOpenRequestTests: XCTestCase {
    @MainActor private final class Fixture {
        let registry = SenkoWindowRegistry()
        let coordinator = DeepLinkCoordinator()
        let a = SenkoWindowContext()
        let b = SenkoWindowContext()
        var key: UUID
        /// The chat each window shows.
        var sessions: [UUID: Set<String>] = [:]

        init() {
            key = a.id
            sessions = [a.id: ["chatA"], b.id: ["chatB"]]
            for context in [a, b] { context.registry = registry }
            registry.candidate = { [unowned self] in
                WindowCandidate(id: $0.id, isKey: $0.id == key, isForeground: true, sessionIds: sessions[$0.id] ?? [])
            }
            registry.register(a)
            registry.register(b)
        }
    }

    private let url = URL(fileURLWithPath: "/tmp/A.docx")

    func testOnlyTargetWindowClaims() {
        let f = Fixture()
        f.coordinator.requestDocument(url, from: "chatB")
        XCTAssertFalse(f.coordinator.claim(.document, for: f.a))
        XCTAssertTrue(f.coordinator.claim(.document, for: f.b))
        XCTAssertEqual(f.coordinator.pendingOfficeDocument, url)
    }

    func testRequestIsClaimedOnce() {
        let f = Fixture()
        f.coordinator.requestDocument(url, from: "chatB")
        XCTAssertTrue(f.coordinator.claim(.document, for: f.b))
        XCTAssertFalse(f.coordinator.claim(.document, for: f.b))
    }

    func testSameURLCanBeRequestedAgain() {
        let f = Fixture()
        f.coordinator.requestDocument(url)
        XCTAssertTrue(f.coordinator.claim(.document, for: f.a))
        f.coordinator.requestDocument(url)
        XCTAssertTrue(f.coordinator.claim(.document, for: f.a))
    }

    func testNewWindowDoesNotClaimAnOldRequest() {
        let f = Fixture()
        f.coordinator.requestImageProject(url)
        XCTAssertTrue(f.coordinator.claim(.imageProject, for: f.a))
        let c = SenkoWindowContext()
        c.registry = f.registry
        f.registry.register(c)
        f.key = c.id
        XCTAssertFalse(f.coordinator.claim(.imageProject, for: c))
    }

    func testNilWindowClaimsLikeTheOnlyWindow() {
        let coordinator = DeepLinkCoordinator()
        coordinator.requestDocument(url)
        XCTAssertTrue(coordinator.claim(.document, for: nil))
        XCTAssertFalse(coordinator.claim(.document, for: nil))
    }

    func testKindsAreClaimedSeparately() {
        let f = Fixture()
        f.coordinator.requestDocument(url)
        f.coordinator.requestImageProject(url)
        XCTAssertTrue(f.coordinator.claim(.document, for: f.a))
        XCTAssertTrue(f.coordinator.claim(.imageProject, for: f.a))
    }
}
