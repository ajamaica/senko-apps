import XCTest
@testable import Senko

@MainActor
final class AIDataSharingConsentTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "AIDataSharingConsentTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testStartsWithoutPermission() {
        XCTAssertFalse(AIDataSharingConsent(defaults: defaults).accepted)
    }

    func testAllowPersistsCurrentVersion() async throws {
        let consent = AIDataSharingConsent(defaults: defaults)
        consent.allow()
        XCTAssertTrue(consent.accepted)
        XCTAssertTrue(AIDataSharingConsent(defaults: defaults).accepted)
        try await consent.requirePermission()
    }

    func testEarlierVersionDoesNotAuthorize() {
        defaults.set(AIDataSharingConsent.version - 1, forKey: AIDataSharingConsent.key)
        XCTAssertFalse(AIDataSharingConsent(defaults: defaults).accepted)
    }

    func testDeclineBlocksWithoutAskingAgain() async {
        let consent = AIDataSharingConsent(defaults: defaults)
        consent.decline()
        XCTAssertFalse(consent.accepted)
        XCTAssertFalse(AIDataSharingConsent(defaults: defaults).accepted)
        do {
            try await consent.requirePermission()
            XCTFail("Sharing should be blocked after Not now")
        } catch {
            XCTAssertTrue(error is AIDataSharingError)
        }
    }

    func testAllowCannotBeWithdrawn() async throws {
        let consent = AIDataSharingConsent(defaults: defaults)
        consent.allow()
        consent.decline()
        XCTAssertTrue(consent.accepted)
        XCTAssertTrue(AIDataSharingConsent(defaults: defaults).accepted)
        try await consent.requirePermission()
    }

    func testAppleModelsSkipPermission() {
        let local = AppleAgentProvider(model: LLMModel(id: AppleAI.localID, displayName: "Local", provider: "Apple"))
        XCTAssertFalse(local.sendsDataToThirdParty)
    }
}
