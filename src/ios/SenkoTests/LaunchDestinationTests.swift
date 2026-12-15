import XCTest
@testable import Senko

final class LaunchDestinationTests: XCTestCase {
    private typealias L = LaunchDestination
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func resolve(_ change: (inout L.Signals) -> Void = { _ in }, notification: String? = nil, asked: UnsafeMutablePointer<Bool>? = nil) -> L {
        var s = L.Signals(now: now)
        change(&s)
        return L.resolve(s) { asked?.pointee = true; return notification }
    }

    func testIntentOutranksEverything() {
        let busy: (inout L.Signals) -> Void = { $0.hasPendingShare = true; $0.crashLoop = true; $0.launchScreen = 2; $0.quickActionPending = true }
        XCTAssertEqual(resolve({ busy(&$0); $0.deepLinkTarget = "d"; $0.windowTarget = "w" }, notification: "n"), .deepLink("d"))
        XCTAssertEqual(resolve({ busy(&$0); $0.windowTarget = "w" }, notification: "n"), .open("w"))
        XCTAssertEqual(resolve(busy, notification: "n"), .open("n"))
    }

    func testNotificationIsOnlyConsumedWhenReached() {
        var asked = false
        _ = resolve({ $0.deepLinkTarget = "d" }, notification: "n", asked: &asked)
        XCTAssertFalse(asked)
        _ = resolve({ $0.windowTarget = "w" }, notification: "n", asked: &asked)
        XCTAssertFalse(asked)
        _ = resolve({ $0.launchScreen = 3 }, notification: nil, asked: &asked)
        XCTAssertTrue(asked)
    }

    func testInFlightWorkThenShareThenCrashLoop() {
        XCTAssertEqual(resolve({ $0.notificationHandledRecently = true; $0.hasPendingShare = true; $0.launchScreen = 2 }), .stay)
        XCTAssertEqual(resolve({ $0.quickActionPending = true; $0.launchScreen = 2 }), .stay)
        XCTAssertEqual(resolve({ $0.shareAlreadyHandled = true; $0.hasPendingShare = true }), .stay)
        XCTAssertEqual(resolve({ $0.hasPendingShare = true; $0.crashLoop = true }), .newChatForShare)
        XCTAssertEqual(resolve({ $0.crashLoop = true; $0.launchScreen = 2 }), .recoverFromCrashLoop)
    }

    func testLaunchSessionSetting() {
        let fresh = (id: "latest", updatedAt: now.addingTimeInterval(-60))
        let old = (id: "latest", updatedAt: now.addingTimeInterval(-16 * 60))
        XCTAssertEqual(resolve({ $0.launchScreen = 1; $0.latest = fresh }), .open("latest"))
        XCTAssertEqual(resolve({ $0.launchScreen = 1 }), .stay)
        XCTAssertEqual(resolve({ $0.launchScreen = 2 }), .newChat)
        XCTAssertEqual(resolve({ $0.launchScreen = 3; $0.latest = old }), .stay)
        for auto in [0, 7] {
            XCTAssertEqual(resolve({ $0.launchScreen = auto }), .stay)
            XCTAssertEqual(resolve({ $0.launchScreen = auto; $0.latest = old }), .newChat)
            XCTAssertEqual(resolve({ $0.launchScreen = auto; $0.latest = old; $0.isWideLayout = true }), .newChat)
            XCTAssertEqual(resolve({ $0.launchScreen = auto; $0.latest = fresh }), .stay)
            XCTAssertEqual(resolve({ $0.launchScreen = auto; $0.latest = fresh; $0.isWideLayout = true }), .open("latest"))
        }
        let edge = (id: "latest", updatedAt: now.addingTimeInterval(-15 * 60))
        XCTAssertEqual(resolve({ $0.launchScreen = 0; $0.latest = edge }), .stay, "exactly 15 minutes is not 'away'")
    }
}
