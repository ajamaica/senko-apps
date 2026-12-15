import Foundation
import WebKit
import XCTest
@testable import Senko

/// Second review of the app-scheme fix: The app's own schemes never open from a web page. Made-up chats and files only.
@MainActor
final class OwnSchemesTests: SenkoChatPageFixture {
    func testTheAppsOwnSchemesNeverOpenFromAWebPage() {
        let own = ((Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]) ?? [])
            .flatMap { ($0["CFBundleURLSchemes"] as? [String]) ?? [] }
        XCTAssertFalse(own.isEmpty)
        for scheme in own + ["SENKO-MCP"] {
            let decision = PreviewNavigationPolicy.decide(URL(string: "\(scheme)://callback?code=made-up"), page: .webTapped,
                                                          isMainFrame: true, isLinkActivated: true, recentTap: true)
            XCTAssertEqual(decision, .cancel, scheme)
        }
    }
}
