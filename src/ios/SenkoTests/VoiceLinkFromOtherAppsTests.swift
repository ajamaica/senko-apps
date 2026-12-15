import XCTest
@testable import Senko

/// `senko://action/voice_chat` from another app opens a plain new chat: only
/// Senko's own widget link, which carries a key kept in the App Group, starts
/// with the microphone on.
@MainActor
final class VoiceLinkFromOtherAppsTests: XCTestCase {
    override func tearDown() async throws {
        QuickActionWorkflow.shared.reset(reason: "test")
        _ = QuickActionRouter.shared.consumeWidgetDraft()
    }

    func testALinkWithoutTheKeyOpensAPlainChat() {
        let router = QuickActionRouter.shared
        for link in ["senko://action/voice_chat", "senko://action/voice_chat?key=made-up-guess"] {
            QuickActionWorkflow.shared.reset(reason: "test")
            let before = router.newChatTrigger
            DeepLinkRouter.handle(url: URL(string: link)!, shareCoordinator: .shared)
            XCTAssertEqual(router.newChatTrigger, before + 1, "a new chat still opens: \(link)")
            XCTAssertEqual(QuickActionWorkflow.shared.state, .idle, "no voice start from \(link)")
        }
    }

    func testTheWidgetsOwnLinkCarriesTheKey() throws {
        let url = SenkoWidgetLinkKey.voiceChatURL()
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.host, "action")
        XCTAssertEqual(components.path, "/voice_chat")
        let key = try XCTUnwrap(components.queryItems?.first { $0.name == "key" }?.value)
        XCTAssertGreaterThanOrEqual(key.count, 32)
        XCTAssertTrue(SenkoWidgetLinkKey.admits(key))
        XCTAssertFalse(SenkoWidgetLinkKey.admits(nil))
        XCTAssertFalse(SenkoWidgetLinkKey.admits(""))
        XCTAssertFalse(SenkoWidgetLinkKey.admits("made-up-guess"))
        XCTAssertEqual(SenkoWidgetLinkKey.voiceChatURL(), url, "the key stays the same, so a placed widget keeps working")
    }
}
