import Foundation
import WebKit
import XCTest
@testable import Senko

/// Second review of the app-scheme fix: senko:// only from a page that has a senko:// address. Made-up chats and files only.
@MainActor
final class SenkoNavigationSourceTests: SenkoChatPageFixture {
    func testOnlyASenkoServedPageNavigatesToTheScheme() {
        XCTAssertEqual(PreviewNavigationPolicy.decide(URL(string: "senko://workspace/a.html"), page: .chatFile(grant: site(0)),
                                                      isMainFrame: true, isLinkActivated: true, recentTap: true), .cancel,
                       "a file:// page outside the scheme")
    }
}
