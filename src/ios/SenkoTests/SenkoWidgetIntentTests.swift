import XCTest
@testable import Senko

final class SenkoWidgetIntentTests: XCTestCase {
    func testRoutesRoundTripAndRejectMalformedDestinations() {
        let routes: [SenkoWidgetRoute] = [.newChat, .voiceChat, .task("chess"), .session("a:b"), .stop("abc")]
        for route in routes {
            XCTAssertEqual(SenkoWidgetRoute(encoded: route.encoded), route)
        }
        for bad in ["", "task", "task:", "new_chat:x", "unknown:1"] {
            XCTAssertNil(SenkoWidgetRoute(encoded: bad), bad)
        }
    }

    @MainActor
    func testBridgeQueuesRoutesUntilHandlerIsInstalled() {
        let original = SenkoWidgetActionBridge.handler
        defer { SenkoWidgetActionBridge.handler = original }
        SenkoWidgetActionBridge.handler = nil
        SenkoWidgetActionBridge.dispatch(.voiceChat)
        SenkoWidgetActionBridge.dispatch(.task("event"))
        var received: [SenkoWidgetRoute] = []
        SenkoWidgetActionBridge.handler = { received.append($0) }
        XCTAssertEqual(received, [.voiceChat, .task("event")])
        SenkoWidgetActionBridge.dispatch(.newChat)
        XCTAssertEqual(received, [.voiceChat, .task("event"), .newChat])
    }

    @MainActor
    func testOpenIntentStagesTaskDraft() async throws {
        SenkoWidgetAppBridge.install()
        let router = QuickActionRouter.shared
        let initial = router.newChatTrigger
        _ = try await OpenSenkoWidgetIntent(.task("chess")).perform()
        XCTAssertEqual(router.newChatTrigger, initial + 1)
        XCTAssertTrue(router.consumeWidgetDraft()?.contains("chess") == true)
    }
}
