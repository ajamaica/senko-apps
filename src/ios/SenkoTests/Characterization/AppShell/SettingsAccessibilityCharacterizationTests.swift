import SwiftUI
import XCTest
@testable import Senko

/// The accessibility identifiers UI tests drive on the settings screens
/// owned by the AS spec (§5.6, §5.7, §8.5) and the background screen
/// (BI §3.11), read from the hosted views' accessibility trees.
@MainActor
final class SettingsAccessibilityCharacterizationTests: XCTestCase {
    private var host: ChatScreenHost!

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
    }

    private func identifiers<V: View>(_ view: V, settle: TimeInterval = 1.0) -> Set<String> {
        let window = host.host(NavigationStack { view }, height: 2400, settleFor: settle)
        return Set(host.nodes(in: window).map(\.identifier).filter { !$0.isEmpty })
    }

    func testAboutLicensesLink() {
        XCTAssertTrue(identifiers(AboutView()).contains("about.licenses"))
    }

    // identity.* (assistant identity) are not exposed by the hosted Form in a
    // unit-test window; AssistantIdentitySettingsUITests drives them instead.

    func testLockScreen() {
        let ids = identifiers(AppLockOverlay(store: SessionLockStore.shared, authenticatesOnShow: false))
        for id in ["appLock.screen", "appLock.hint", "appLock.unlock"] {
            XCTAssertTrue(ids.contains(id), "\(id) in \(ids.sorted())")
        }
    }

    func testPermissionRulesListEverySettingsCommand() {
        let ids = identifiers(OffloadPermissionSettingsView(), settle: 1.5)
        let expected = OffloadPermissionManager.allCommands.filter(\.showInSettings).map { "permission.rule.\($0.name)" }
        // Code adds its own row and Build machines' (senko-machines) while its flag is on.
        XCTAssertEqual(expected.count, CodeFeature.isEnabled ? 17 : 15)
        for id in expected { XCTAssertTrue(ids.contains(id), "\(id) in \(ids.sorted())") }
    }

    func testBackgroundNotificationRows() {
        let ids = identifiers(EnhancedBackgroundSettingsView(), settle: 1.5)
        for id in ["background.taskNotifications", "background.deviceNotifications"] {
            XCTAssertTrue(ids.contains(id), "\(id) in \(ids.sorted())")
        }
    }
}
