import Foundation
import XCTest
@testable import Senko

/// A saved web app never opens a website outside itself directly: a link the
/// user really touched asks first, with the address shown; anything else is dropped.
final class WebAppOutsideLinkTests: XCTestCase {
    private let site = URL(string: "https://stub.example/")!

    func testOnlyATouchedLinkAsksAndNothingOpensDirectly() {
        XCTAssertEqual(WebAppOutsideLink.decide(site, isMainFrame: true, isLinkActivated: true, recentTap: true), .ask,
                       "even a touched link asks first")
        XCTAssertEqual(WebAppOutsideLink.decide(site, isMainFrame: true, isLinkActivated: true, recentTap: false), .ignore,
                       "a script's a.click() with no touch: dropped")
        XCTAssertEqual(WebAppOutsideLink.decide(site, isMainFrame: true, isLinkActivated: false, recentTap: true), .ignore,
                       "a script navigation right after a touch: dropped")
        XCTAssertEqual(WebAppOutsideLink.decide(site, isMainFrame: true, isLinkActivated: false, recentTap: false), .ignore)
    }

    @MainActor
    func testTheConfirmationSaysWhereASavedAppOpensIt() {
        XCTAssertNotEqual(OpenInBrowserConfirmation.message(opensOutside: true), OpenInBrowserConfirmation.message(opensOutside: false))
        XCTAssertEqual(OpenInBrowserConfirmation.message(opensOutside: true),
                       AppLocalized("It opens in Safari or in the app for this address. Check the address first."))
    }

    func testFramesAndOtherSchemesAreDropped() {
        XCTAssertEqual(WebAppOutsideLink.decide(site, isMainFrame: false, isLinkActivated: true, recentTap: true), .ignore)
        for address in ["tel:123", "mailto:a@b.example", "itms-apps://x", "made-up-app://x"] {
            XCTAssertEqual(WebAppOutsideLink.decide(URL(string: address)!, isMainFrame: true, isLinkActivated: true, recentTap: true),
                           .ignore, address)
        }
    }
}
