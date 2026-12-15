import Foundation
import XCTest
@testable import Senko

/// Where a preview's navigations may go: web schemes load; `senko:` only in a
/// chat page; `file:` only inside the page's own grant; any other scheme only
/// for a web page the user opened, on a tapped main-frame link.
final class PreviewNavigationPolicyTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/tmp/made-up/site", isDirectory: true)

    private func decide(_ address: String, _ page: PreviewNavigationPolicy.Page, main: Bool = true, link: Bool = true,
                        tap: Bool = true) -> PreviewNavigationPolicy.Decision {
        PreviewNavigationPolicy.decide(URL(string: address), page: page, isMainFrame: main, isLinkActivated: link, recentTap: tap)
    }

    func testWebSchemesLoadEverywhere() {
        for page in [PreviewNavigationPolicy.Page.chatFile(grant: nil), .webTapped, .webRecord] {
            for address in ["about:blank", "blob:https://a.example/1"] {
                XCTAssertEqual(decide(address, page, link: false, tap: false), .allow, "\(address) \(page)")
            }
        }
        for page in [PreviewNavigationPolicy.Page.webTapped, .webRecord] {
            for address in ["https://a.example/", "http://a.example/"] {
                XCTAssertEqual(decide(address, page, link: false, tap: false), .allow, "\(address) \(page)")
            }
        }
    }

    /// A chat page's own top level never goes to a website. For a link the user
    /// really tapped they are asked to open it in the browser; a script, refresh,
    /// form or timer (or a script's click() without a real touch) is only
    /// stopped. A frame inside the page may still load one.
    func testAChatPageAsksBeforeItsTopLevelGoesToAWebsite() {
        for page in [PreviewNavigationPolicy.Page.chatFile(grant: nil), .chatFile(grant: folder)] {
            for address in ["https://a.example/", "http://a.example/x"] {
                XCTAssertEqual(decide(address, page, link: true, tap: true), .askToOpen, "\(address) \(page)")
                for (link, tap) in [(false, false), (true, false), (false, true)] {
                    XCTAssertEqual(decide(address, page, link: link, tap: tap), .blocked, "\(address) \(page) \(link) \(tap)")
                }
                XCTAssertEqual(decide(address, page, main: false, link: false, tap: false), .allow, "a frame")
            }
        }
    }

    func testChatPagesNeverOpenAnythingOutside() {
        for page in [PreviewNavigationPolicy.Page.chatFile(grant: nil), .chatFile(grant: folder)] {
            for address in ["tel:123", "mailto:a@b.example", "senkoapp://x", "sms:1", "itms-apps://x"] {
                XCTAssertEqual(decide(address, page), .cancel, address)
            }
        }
        XCTAssertEqual(decide("senko://workspace/site/other.html", .chatFile(grant: nil)), .allow, "a senko:// page's own scheme")
        XCTAssertEqual(decide("senko://workspace/site/other.html", .chatFile(grant: folder)), .cancel,
                       "a file:// page has no senko:// address of its own")
        XCTAssertEqual(decide("file:///tmp/made-up/site/other.html", .chatFile(grant: folder)), .allow)
        XCTAssertEqual(decide("file:///tmp/made-up/elsewhere.html", .chatFile(grant: folder)), .cancel)
        XCTAssertEqual(decide("file:///tmp/made-up/site/other.html", .chatFile(grant: nil)), .cancel, "a senko:// page has no file grant")
    }

    func testOnlyATappedLinkInAUserOpenedPageLeavesTheApp() {
        XCTAssertEqual(decide("tel:123", .webTapped), .openOutside)
        XCTAssertEqual(decide("tel:123", .webTapped, main: false), .cancel, "an iframe")
        XCTAssertEqual(decide("tel:123", .webTapped, link: false), .cancel, "a script's navigation")
        XCTAssertEqual(decide("tel:123", .webTapped, tap: false), .cancel, "no real touch just before")
        XCTAssertEqual(decide("tel:123", .webRecord), .cancel, "a page the agent opened")
        XCTAssertEqual(decide("senko://workspace/x", .webTapped), .cancel, "never the app's scheme from a web page")
        XCTAssertEqual(decide("file:///etc/hosts", .webTapped), .cancel)
    }
}
